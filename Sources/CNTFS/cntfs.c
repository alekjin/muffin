/*
 * MUFFIN glue around ntfs-3g: format a partition with mkntfs and copy a directory
 * tree into it with libntfs-3g, without FUSE or a kernel driver. The partition is
 * passed as an already open descriptor ("fd:N" device name, see lib/unix_io.c).
 */
#include "config.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "ntfs-3g/types.h"
#include "ntfs-3g/attrib.h"
#include "ntfs-3g/device.h"
#include "ntfs-3g/dir.h"
#include "ntfs-3g/inode.h"
#include "ntfs-3g/logging.h"
#include "ntfs-3g/unistr.h"
#include "ntfs-3g/volume.h"

#include "include/cntfs.h"

extern int mkntfs_main(int argc, char *argv[]);

/* Warnings and errors only (mkntfs and DEBUG builds turn on chatty levels). */
static void quiet_logging(void)
{
	ntfs_log_set_handler(ntfs_log_handler_stderr);
	ntfs_log_clear_levels(NTFS_LOG_LEVEL_DEBUG | NTFS_LOG_LEVEL_TRACE | NTFS_LOG_LEVEL_ENTER |
			      NTFS_LOG_LEVEL_LEAVE | NTFS_LOG_LEVEL_INFO | NTFS_LOG_LEVEL_QUIET |
			      NTFS_LOG_LEVEL_VERBOSE | NTFS_LOG_LEVEL_PROGRESS);
}

extern int optreset;

int cntfs_mkntfs(int fd, uint64_t offset, uint64_t size, uint32_t sector_size, uint32_t cluster_size,
                 const char *label, uint64_t hidden_sectors)
{
	char dev[48], secsize[16], clsize[16], hidden[32], sectors[32];
	uint32_t ss = (sector_size >= 512 && (sector_size & (sector_size - 1)) == 0) ? sector_size : 512;
	snprintf(dev, sizeof(dev), "fd:%d:%llu", fd, (unsigned long long)offset);
	snprintf(secsize, sizeof(secsize), "%u", (unsigned)ss);
	snprintf(hidden, sizeof(hidden), "%llu", (unsigned long long)hidden_sectors);
	snprintf(sectors, sizeof(sectors), "%llu", (unsigned long long)(size / ss));
	/* -F: not a block device by path; -Q: quick; -p/-H/-S: geometry for BIOS boot */
	char *argv[20];
	int argc = 0;
	argv[argc++] = "mkntfs";
	argv[argc++] = "-F";
	argv[argc++] = "-Q";
	argv[argc++] = "-q";
	argv[argc++] = "-s"; argv[argc++] = secsize;
	if (cluster_size >= ss && (cluster_size & (cluster_size - 1)) == 0) {
		snprintf(clsize, sizeof(clsize), "%u", (unsigned)cluster_size);
		argv[argc++] = "-c"; argv[argc++] = clsize;
	}
	argv[argc++] = "-L"; argv[argc++] = (char *)label;
	argv[argc++] = "-p"; argv[argc++] = hidden;
	argv[argc++] = "-H"; argv[argc++] = "255";
	argv[argc++] = "-S"; argv[argc++] = "63";
	argv[argc++] = dev;
	argv[argc++] = sectors;
	argv[argc] = NULL;
	optind = 1;
	optreset = 1;
	int r = mkntfs_main(argc, argv);
	quiet_logging();
	return r;
}

struct copy_ctx {
	ntfs_volume *vol;
	cntfs_progress progress;
	void *user;
	volatile int *cancel;
	uint64_t done;
	char *buf;
	int err;
};

#define CHUNK (4 * 1024 * 1024)

static int copy_file(struct copy_ctx *c, ntfs_inode *dir, const ntfschar *uname, int ulen, const char *src)
{
	int in = open(src, O_RDONLY);
	if (in < 0)
		return -errno;
	ntfs_inode *ni = ntfs_create(dir, const_cpu_to_le32(0), (ntfschar *)uname, ulen, S_IFREG);
	if (!ni) {
		close(in);
		return -errno;
	}
	ntfs_attr *na = ntfs_attr_open(ni, AT_DATA, AT_UNNAMED, 0);
	if (!na) {
		ntfs_inode_close_in_dir(ni, dir);
		close(in);
		return -errno;
	}
	int r = 0;
	s64 pos = 0;
	ssize_t n;
	while ((n = read(in, c->buf, CHUNK)) > 0) {
		if (c->cancel && *c->cancel) { r = -ECANCELED; break; }
		s64 w = 0;
		while (w < n) {
			s64 k = ntfs_attr_pwrite(na, pos + w, n - w, c->buf + w);
			if (k <= 0) { r = -(errno ? errno : EIO); goto out; }
			w += k;
		}
		pos += n;
		c->done += n;
		if (c->progress)
			c->progress(c->user, c->done);
	}
	if (n < 0)
		r = -errno;
out:
	ntfs_attr_close(na);
	ntfs_inode_close_in_dir(ni, dir);
	close(in);
	return r;
}

static int copy_dir(struct copy_ctx *c, ntfs_inode *dir, const char *src)
{
	DIR *d = opendir(src);
	if (!d)
		return -errno;
	struct dirent *e;
	int r = 0;
	while (!r && (e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, ".."))
			continue;
		if (c->cancel && *c->cancel) { r = -ECANCELED; break; }
		char path[4096];
		int plen = snprintf(path, sizeof(path), "%s/%s", src, e->d_name);
		if (plen < 0 || (size_t)plen >= sizeof(path)) { r = -ENAMETOOLONG; break; }
		struct stat st;
		if (stat(path, &st)) { r = -errno; break; }
		ntfschar *uname = NULL;
		int ulen = ntfs_mbstoucs(e->d_name, &uname);
		if (ulen < 0) { r = -errno; break; }
		/* Merge: an earlier copy (the overlay) wins; existing dirs are reused. */
		u64 existing = ntfs_inode_lookup_by_name(dir, uname, ulen);
		if (existing != (u64)-1) {
			if (S_ISDIR(st.st_mode)) {
				ntfs_inode *sub = ntfs_inode_open(c->vol, MREF(existing));
				r = sub ? copy_dir(c, sub, path) : -errno;
				if (sub)
					ntfs_inode_close_in_dir(sub, dir);
			}
			free(uname);
			continue;
		}
		if (S_ISDIR(st.st_mode)) {
			ntfs_inode *sub = ntfs_create(dir, const_cpu_to_le32(0), uname, ulen, S_IFDIR);
			if (!sub)
				r = -errno;
			else {
				r = copy_dir(c, sub, path);
				/* Close with the open parent, or ntfs-3g re-reads a stale parent from disk. */
				ntfs_inode_close_in_dir(sub, dir);
			}
		} else if (S_ISREG(st.st_mode)) {
			r = copy_file(c, dir, uname, ulen, path);
		}
		free(uname);
	}
	closedir(d);
	return r;
}

int cntfs_copy_tree(int fd, uint64_t offset, const char *src_root, cntfs_progress progress, void *user,
		    volatile int *cancel)
{
	char dev[48];
	snprintf(dev, sizeof(dev), "fd:%d:%llu", fd, (unsigned long long)offset);
	setlocale(LC_CTYPE, "en_US.UTF-8");	/* ntfs_mbstoucs() converts with the C locale */
	quiet_logging();

	struct ntfs_device *device = ntfs_device_alloc(dev, 0, &ntfs_device_default_io_ops, NULL);
	if (!device)
		return -errno;
	ntfs_volume *vol = ntfs_device_mount(device, 0);
	if (!vol) {
		int err = errno;
		ntfs_device_free(device);
		return -err;
	}
	struct copy_ctx c = { vol, progress, user, cancel, 0, malloc(CHUNK), 0 };
	int r = -ENOMEM;
	if (c.buf) {
		ntfs_inode *root = ntfs_inode_open(vol, FILE_root);
		if (!root)
			r = -errno;
		else {
			r = copy_dir(&c, root, src_root);
			ntfs_inode_close(root);
		}
		free(c.buf);
	}
	if (ntfs_umount(vol, FALSE) && !r)
		r = -errno;
	return r;
}
