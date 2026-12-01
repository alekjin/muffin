/*
 * MUFFIN BIOS boot code for Linux ISO mode and FreeDOS, following Rufus' WriteMBR(),
 * WriteSBR(), WritePBR() (src/format.c) and InstallSyslinux() (src/syslinux.c)
 * (GPLv3+, Copyright © 2011-2025 Pete Batard), using ms-sys (GPLv2+) and
 * Syslinux' libfat/libinstaller (GPLv2+, Copyright 1998-2008 H. Peter Anvin).
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "file.h"
#include "br.h"
#include "fat32.h"
#include "include/cmuffin.h"
#include "syslinux/libfat.h"
#include "syslinux/setadv.h"
#include "syslinux/syslinux.h"
#include "syslinux/syslxfs.h"

/* Set partition 1 active with the given type, like Rufus' WriteMBR() for BIOS targets. */
static int set_active(FILE *fp, uint8_t type)
{
	const uint8_t active = 0x80;
	return write_data(fp, 0x1BE, &active, 1) && (type == 0 || write_data(fp, 0x1C2, &type, 1));
}

int mssys_write_freedos_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE *fp = (FILE*)&fake;
	int i;

	set_bytes_per_sector(sector_size);
	if (!write_win7_mbr(fp))
		return -1;
	if (!set_active(fp, 0x0C))
		return -2;
	fake._offset = partition_offset;
	for (i = 0; i < 2; i++) {    /* primary and backup (+6 sectors) boot record */
		if (!is_fat_32_fs(fp))
			return -3;
		if (!write_fat_32_fd_br(fp, 1))
			return -4;
		fake._offset += 6 * (uint64_t)sector_size;
	}
	return 0;
}

int mssys_check_freedos_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE *fp = (FILE*)&fake;

	set_bytes_per_sector(sector_size);
	if (!is_win7_mbr(fp))
		return 0;
	fake._offset = partition_offset;
	return is_fat_32_fs(fp) && entire_fat_32_fd_br_matches(fp);
}

int muffin_write_grub2(int fd, uint32_t sector_size, uint64_t partition_offset, const uint8_t *core, uint32_t core_len)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE *fp = (FILE*)&fake;

	set_bytes_per_sector(sector_size);
	/* core.img goes right after the MBR and must end before the first partition */
	if (0x200 + (uint64_t)core_len > partition_offset)
		return -1;
	if (!write_grub2_mbr(fp) || !set_active(fp, 0))
		return -2;
	return write_data(fp, 0x200, core, core_len) ? 0 : -3;
}

int muffin_check_grub2(int fd, uint32_t sector_size)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	set_bytes_per_sector(sector_size);
	return is_grub2_mbr((FILE*)&fake);
}

/* ---- Syslinux ---- */

uint8_t *syslinux_ldlinux_buf[2] = { NULL, NULL };
uint32_t syslinux_ldlinux_len[2];
uint32_t SECTOR_SHIFT = 9, SECTOR_SIZE = 512;
uint32_t LIBFAT_SECTOR_SHIFT = 9, LIBFAT_SECTOR_SIZE = 512, LIBFAT_SECTOR_MASK = 511;

static int g_fd;
static uint64_t g_offset;

static int libfat_pread(intptr_t pp, void *buf, size_t secsize, libfat_sector_t sector)
{
	(void)pp;
	return pread(g_fd, buf, secsize, (off_t)(g_offset + sector * secsize)) == (ssize_t)secsize ? (int)secsize : 0;
}

void muffin_syslinux_adv(uint8_t *out)
{
	syslinux_reset_adv(out);
}

int muffin_syslinux_install(int fd, uint32_t sector_size, uint64_t partition_offset,
                            const uint8_t *ldlinux_sys, uint32_t sys_len, const uint8_t *ldlinux_bss, uint32_t bss_len,
                            const char *subdir)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE *fp = (FILE*)&fake;
	struct libfat_filesystem *fs;
	libfat_sector_t s, *sectors = NULL;
	uint8_t *image = NULL, *bss = NULL, *sect = NULL;
	int r = -1, nsectors = 0, total, i, fs_type;
	int32_t cluster;
	uint32_t shift = 0;

	while ((1u << shift) < sector_size)
		shift++;
	SECTOR_SIZE = LIBFAT_SECTOR_SIZE = sector_size;
	SECTOR_SHIFT = LIBFAT_SECTOR_SHIFT = shift;
	LIBFAT_SECTOR_MASK = sector_size - 1;
	g_fd = fd;
	g_offset = partition_offset;

	/* syslinux_patch() edits these in place: work on copies */
	image = malloc(sys_len);
	bss = malloc(bss_len);
	sect = malloc(sector_size);
	if (image == NULL || bss == NULL || sect == NULL)
		goto out;
	memcpy(image, ldlinux_sys, sys_len);
	memcpy(bss, ldlinux_bss, bss_len);
	syslinux_ldlinux_buf[0] = image; syslinux_ldlinux_len[0] = sys_len;
	syslinux_ldlinux_buf[1] = bss; syslinux_ldlinux_len[1] = bss_len;

	if (pread(fd, sect, sector_size, (off_t)partition_offset) != (ssize_t)sector_size ||
	    syslinux_check_bootsect(sect, &fs_type) != NULL) {
		r = -2;
		goto out;
	}

	/* Map ldlinux.sys (written by the caller as image + ADV) to device sectors */
	total = (int)((sys_len + 2 * ADV_SIZE + sector_size - 1) >> shift);
	sectors = calloc(total, sizeof(*sectors));
	fs = libfat_open(libfat_pread, 0);
	if (sectors == NULL || fs == NULL) {
		r = -3;
		goto out;
	}
	cluster = libfat_searchdir(fs, 0, "LDLINUX SYS", NULL);
	for (s = cluster > 0 ? libfat_clustertosector(fs, cluster) : 0; s && nsectors < total; s = libfat_nextsector(fs, s))
		sectors[nsectors++] = s;
	libfat_close(fs);
	if (nsectors < total) {
		r = -4;
		goto out;
	}

	if (syslinux_patch(sectors, nsectors, 0, 0, subdir, NULL) < 0) {
		r = -5;
		goto out;
	}

	/* Rewrite the patched image over ldlinux.sys, sector by sector */
	for (i = 0; (uint32_t)i * sector_size < sys_len; i++) {
		uint32_t n = sys_len - i * sector_size < sector_size ? sys_len - i * sector_size : sector_size;
		off_t at = (off_t)(partition_offset + sectors[i] * sector_size);
		if (pread(fd, sect, sector_size, at) != (ssize_t)sector_size)
			goto out;
		memcpy(sect, image + (size_t)i * sector_size, n);
		if (pwrite(fd, sect, sector_size, at) != (ssize_t)sector_size)
			goto out;
	}

	/* Boot sector: keep the FAT BPB, merge in the Syslinux code */
	if (pread(fd, sect, sector_size, (off_t)partition_offset) != (ssize_t)sector_size)
		goto out;
	syslinux_make_bootsect(sect, VFAT);
	if (pwrite(fd, sect, sector_size, (off_t)partition_offset) != (ssize_t)sector_size)
		goto out;

	set_bytes_per_sector(sector_size);
	r = (write_syslinux_mbr(fp) && set_active(fp, 0x0C)) ? 0 : -6;

out:
	syslinux_ldlinux_buf[0] = syslinux_ldlinux_buf[1] = NULL;
	free(image);
	free(bss);
	free(sect);
	free(sectors);
	return r;
}

int muffin_check_syslinux(int fd, uint32_t sector_size)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	set_bytes_per_sector(sector_size);
	return is_syslinux_mbr((FILE*)&fake);
}
