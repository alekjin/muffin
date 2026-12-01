#ifndef CNTFS_H
#define CNTFS_H

#include <stdint.h>

/* The partition is addressed as `offset` bytes into the whole-disk descriptor `fd`,
   so a single authorized descriptor (authopen) serves every step. */

/* Format `size` bytes at `offset` as NTFS (mkntfs, quick). `cluster_size` of 0 uses
   mkntfs's default; `hidden_sectors` is the partition's start sector. 0 on success. */
int cntfs_mkntfs(int fd, uint64_t offset, uint64_t size, uint32_t sector_size, uint32_t cluster_size,
                 const char *label, uint64_t hidden_sectors);

typedef void (*cntfs_progress)(void *user, uint64_t bytes_copied);

/* Copy every file and directory under `src_root` into the root of the NTFS volume.
   Files that already exist are kept (so copy an overlay first, then the base tree).
   Returns 0 or a negative errno. `*cancel` != 0 stops the copy (-ECANCELED). */
int cntfs_copy_tree(int fd, uint64_t offset, const char *src_root, cntfs_progress progress, void *user,
		    volatile int *cancel);

#endif
