/*
 * MUFFIN: ext2/3/4 formatting on macOS with the libext2fs subset from Rufus (src/ext2fs).
 * The format sequence follows Rufus' FormatExtFs() (src/format_ext.c, GPLv3+,
 * Copyright © 2019-2025 Pete Batard); the I/O manager replaces Rufus' nt_io.c with
 * pread/pwrite on an already-open device at a partition offset (bounce-buffered so
 * that every device access is whole sectors).
 *
 * This program is free software: you can redistribute it and/or modify it under the terms
 * of the GNU General Public License as published by the Free Software Foundation, either
 * version 3 of the License, or (at your option) any later version.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "ext2fs/ext2fs.h"
#include "include/cext2.h"

/* The library logs through these (Rufus provides them in its UI code). */
void uprintf(const char *format, ...) { (void)format; }
const char *error_message(long code)
{
	static char buf[64];
	snprintf(buf, sizeof(buf), "ext2fs error %ld", code);
	return buf;
}
errcode_t ext2fs_print_progress(int64_t cur, int64_t max) { (void)cur; (void)max; return 0; }
/* The caller unmounted the disk before formatting (Rufus' ismounted.c is Windows-only). */
errcode_t ext2fs_check_mount_point(const char *file, int *mount_flags, char *mtpt, int mtlen)
{
	(void)file; (void)mtpt; (void)mtlen;
	*mount_flags = 0;
	return 0;
}

/* ---- I/O manager over (fd, partition offset) ---- */

static struct { int fd; uint64_t offset; uint32_t sector; } dev;

static errcode_t dev_rw(int write, uint64_t pos, size_t len, void *data)
{
	uint64_t start = pos - pos % dev.sector;
	uint64_t end = (pos + len + dev.sector - 1) / dev.sector * dev.sector;
	size_t span = (size_t)(end - start);
	uint8_t *bounce;
	ssize_t n;

	if (start == pos && span == len) {
		n = write ? pwrite(dev.fd, data, len, (off_t)(dev.offset + pos)) : pread(dev.fd, data, len, (off_t)(dev.offset + pos));
		return n == (ssize_t)len ? 0 : (errno ? errno : EXT2_ET_SHORT_READ);
	}
	bounce = malloc(span);
	if (bounce == NULL)
		return EXT2_ET_NO_MEMORY;
	n = pread(dev.fd, bounce, span, (off_t)(dev.offset + start));
	if (n != (ssize_t)span) {
		free(bounce);
		return errno ? errno : EXT2_ET_SHORT_READ;
	}
	if (write) {
		memcpy(bounce + (pos - start), data, len);
		n = pwrite(dev.fd, bounce, span, (off_t)(dev.offset + start));
	} else {
		memcpy(data, bounce + (pos - start), len);
	}
	free(bounce);
	return n == (ssize_t)span ? 0 : (errno ? errno : EXT2_ET_SHORT_WRITE);
}

static size_t span_bytes(io_channel channel, int count)
{
	return count < 0 ? (size_t)-count : (size_t)count * (size_t)channel->block_size;
}

static errcode_t fd_read_blk64(io_channel channel, unsigned long long block, int count, void *data)
{
	return dev_rw(0, block * (uint64_t)channel->block_size, span_bytes(channel, count), data);
}

static errcode_t fd_write_blk64(io_channel channel, unsigned long long block, int count, const void *data)
{
	return dev_rw(1, block * (uint64_t)channel->block_size, span_bytes(channel, count), (void *)data);
}

static errcode_t fd_read_blk(io_channel channel, unsigned long block, int count, void *data)
{
	return fd_read_blk64(channel, block, count, data);
}

static errcode_t fd_write_blk(io_channel channel, unsigned long block, int count, const void *data)
{
	return fd_write_blk64(channel, block, count, data);
}

static errcode_t fd_set_blksize(io_channel channel, int blksize)
{
	channel->block_size = blksize;
	return 0;
}

static errcode_t fd_flush(io_channel channel)
{
	(void)channel;
	return fsync(dev.fd) == 0 ? 0 : errno;
}

static errcode_t fd_close(io_channel channel)
{
	if (--channel->refcount > 0)
		return 0;
	free(channel->name);
	free(channel);
	return 0;
}

static errcode_t fd_open(const char *name, int flags, io_channel *channel);

static struct struct_io_manager fd_manager = {
	.magic = EXT2_ET_MAGIC_IO_MANAGER,
	.name = "MUFFIN fd I/O Manager",
	.open = fd_open,
	.close = fd_close,
	.set_blksize = fd_set_blksize,
	.read_blk = fd_read_blk,
	.write_blk = fd_write_blk,
	.flush = fd_flush,
	.read_blk64 = fd_read_blk64,
	.write_blk64 = fd_write_blk64,
};

static errcode_t fd_open(const char *name, int flags, io_channel *channel)
{
	io_channel io = calloc(1, sizeof(*io));
	(void)flags;
	if (io == NULL)
		return EXT2_ET_NO_MEMORY;
	io->magic = EXT2_ET_MAGIC_IO_CHANNEL;
	io->manager = &fd_manager;
	io->name = strdup(name);
	io->block_size = 1024;
	io->refcount = 1;
	*channel = io;
	return 0;
}

/* ---- Format (Rufus' FormatExtFs) ---- */

long cext2_format(int fd, uint64_t offset, uint64_t size, uint32_t sector_size, uint32_t block_size,
                  int version, const char *label, int persistence_conf, char *err, int err_len)
{
	/* Mostly taken from mke2fs.conf */
	static const struct { uint64_t max_size; uint32_t block_size, inode_size, inode_ratio; } defaults[] = {
		{ 3ULL << 20, 1024, 128, 3 },       /* floppy */
		{ 512ULL << 20, 1024, 128, 2 },     /* small */
		{ 4ULL << 30, 4096, 256, 2 },       /* default */
		{ 16ULL << 30, 4096, 256, 3 },      /* big */
		{ 1ULL << 50, 4096, 256, 4 },       /* huge */
	};
	struct ext2_super_block features = { 0 };
	ext2_filsys fs = NULL;
	const char *step = "initialize";
	errcode_t r;
	uint64_t blocks;
	unsigned i;

	dev.fd = fd;
	dev.offset = offset;
	dev.sector = sector_size < 512 ? 512 : sector_size;

	for (i = 0; i < sizeof(defaults) / sizeof(defaults[0]) - 1 && size >= defaults[i].max_size; i++);
	if (block_size == 0)
		block_size = defaults[i].block_size;
	if (block_size < dev.sector)
		block_size = dev.sector;
	for (features.s_log_block_size = 0; EXT2_BLOCK_SIZE(&features) < block_size; features.s_log_block_size++);
	features.s_log_cluster_size = features.s_log_block_size;
	blocks = size / block_size;
	if (version < 4 && blocks >= 0x100000000ULL) {
		snprintf(err, err_len, "volume too large for ext%d", version);
		return EXT2_ET_INVALID_ARGUMENT;
	}

	ext2fs_blocks_count_set(&features, blocks);
	ext2fs_r_blocks_count_set(&features, blocks / 20);    /* 5% reserved, like mke2fs */
	features.s_rev_level = 1;
	features.s_inode_size = defaults[i].inode_size;
	features.s_inodes_count = (blocks >> defaults[i].inode_ratio) > UINT32_MAX ? UINT32_MAX : (uint32_t)(blocks >> defaults[i].inode_ratio);

	ext2fs_set_feature_dir_index(&features);
	ext2fs_set_feature_filetype(&features);
	ext2fs_set_feature_large_file(&features);
	ext2fs_set_feature_sparse_super(&features);
	ext2fs_set_feature_xattr(&features);
	if (version >= 3)
		ext2fs_set_feature_journal(&features);
	if (version >= 4) {
		ext2fs_set_feature_extents(&features);
		ext2fs_set_feature_flex_bg(&features);
		ext2fs_set_feature_huge_file(&features);
		ext2fs_set_feature_dir_nlink(&features);
		ext2fs_set_feature_extra_isize(&features);
		features.s_log_groups_per_flex = 4;
		features.s_min_extra_isize = features.s_want_extra_isize = sizeof(struct ext2_inode_large) - EXT2_GOOD_OLD_INODE_SIZE;
		if (features.s_inode_size < 256)
			features.s_inode_size = 256;
	}
	features.s_default_mount_opts = EXT2_DEFM_XATTR_USER | EXT2_DEFM_ACL;

	r = ext2fs_initialize("muffin", EXT2_FLAG_EXCLUSIVE | EXT2_FLAG_64BITS, &features, &fd_manager, &fs);
	if (r != 0)
		goto out;

	{
		/* Zero 16 blocks from the start of the volume */
		void *buf = calloc(16, fs->io->block_size);
		step = "zero superblock area";
		r = buf ? io_channel_write_blk64(fs->io, 0, 16, buf) : EXT2_ET_NO_MEMORY;
		free(buf);
		if (r != 0)
			goto out;
	}

	arc4random_buf(fs->super->s_uuid, sizeof(fs->super->s_uuid));
	ext2fs_init_csum_seed(fs);
	fs->super->s_def_hash_version = EXT2_HASH_HALF_MD4;
	arc4random_buf(fs->super->s_hash_seed, sizeof(fs->super->s_hash_seed));
	fs->super->s_max_mnt_count = -1;
	fs->super->s_creator_os = EXT2_OS_LINUX;
	fs->super->s_errors = EXT2_ERRORS_CONTINUE;
	if (label != NULL)
		strncpy((char *)fs->super->s_volume_name, label, sizeof(fs->super->s_volume_name));

	step = "allocate tables";
	if ((r = ext2fs_allocate_tables(fs)) != 0)
		goto out;
	step = "convert cluster bitmap";
	if ((r = ext2fs_convert_subcluster_bitmap(fs, &fs->block_map)) != 0)
		goto out;

	step = "zero inode tables";
	for (i = 0; i < fs->group_desc_count; i++) {
		blk64_t cur = ext2fs_inode_table_loc(fs, i);
		int count = ext2fs_div_ceil((fs->super->s_inodes_per_group - ext2fs_bg_itable_unused(fs, i))
			* EXT2_INODE_SIZE(fs->super), EXT2_BLOCK_SIZE(fs->super));
		if ((r = ext2fs_zero_blocks2(fs, cur, count, &cur, &count)) != 0)
			goto out;
	}

	step = "create root directory";
	if ((r = ext2fs_mkdir(fs, EXT2_ROOT_INO, EXT2_ROOT_INO, 0)) != 0)
		goto out;
	fs->umask = 077;
	step = "create lost+found";
	if ((r = ext2fs_mkdir(fs, EXT2_ROOT_INO, 0, "lost+found")) != 0)
		goto out;
	fs->umask = 022;

	for (i = EXT2_ROOT_INO + 1; i < EXT2_FIRST_INODE(fs->super); i++)
		ext2fs_inode_alloc_stats(fs, i, 1);
	ext2fs_mark_ib_dirty(fs);
	step = "reserve bad block inode";
	if ((r = ext2fs_mark_inode_bitmap2(fs->inode_map, EXT2_BAD_INO)) != 0)
		goto out;
	ext2fs_inode_alloc_stats(fs, EXT2_BAD_INO, 1);
	if ((r = ext2fs_update_bb_inode(fs, NULL)) != 0)
		goto out;

	if (version >= 3) {
		step = "create journal";
		if ((r = ext2fs_add_journal_inode(fs, ext2fs_default_journal_size(ext2fs_blocks_count(fs->super)),
		                                  EXT2_MKJOURNAL_NO_MNT_CHECK)) != 0)
			goto out;
	}

	if (persistence_conf) {
		/* Debian Live wants the trailing LF */
		const char *name = "persistence.conf", data[] = "/ union\n";
		unsigned int written = 0, fsize = sizeof(data) - 1;
		uint32_t now = (uint32_t)time(NULL);
		struct ext2_inode inode = { 0 };
		ext2_file_t file;
		ext2_ino_t ino;

		step = "create persistence.conf";
		inode.i_mode = 0100644;
		inode.i_links_count = 1;
		inode.i_atime = inode.i_ctime = inode.i_mtime = now;
		inode.i_size = fsize;
		if ((r = ext2fs_new_inode(fs, EXT2_ROOT_INO, 010755, 0, &ino)) != 0 ||
		    (r = ext2fs_link(fs, EXT2_ROOT_INO, name, ino, EXT2_FT_REG_FILE)) != 0)
			goto out;
		ext2fs_inode_alloc_stats(fs, ino, 1);
		/* Block-mapped (no extents flag): valid on ext2, ext3 and ext4 alike. */
		if ((r = ext2fs_write_new_inode(fs, ino, &inode)) != 0 ||
		    (r = ext2fs_file_open(fs, ino, EXT2_FILE_WRITE, &file)) != 0)
			goto out;
		r = ext2fs_file_write(file, data, fsize, &written);
		ext2fs_file_close(file);
		if (r == 0 && written != fsize)
			r = EXT2_ET_SHORT_WRITE;
		if (r != 0)
			goto out;
	}

	step = "write file system";
	r = ext2fs_close_free(&fs);

out:
	if (r != 0) {
		snprintf(err, err_len, "%s: %s", step, error_message(r));
		if (fs != NULL)
			ext2fs_free(fs);
	}
	return r;
}
