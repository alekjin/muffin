#ifndef CMUFFIN_H
#define CMUFFIN_H

#include <stdint.h>

/*
 * Make an MBR-partitioned FAT32 disk BIOS-bootable for Windows (bootmgr),
 * the same way Rufus does: Windows 7 MBR, partition 1 marked active,
 * FAT32 "PE" boot record on the primary and backup (+6 sectors) boot sectors.
 * fd: open read/write descriptor on the whole disk (/dev/rdiskN).
 * Returns 0 on success, negative on error.
 */
int mssys_write_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset);

/* Returns 1 if the disk carries what mssys_write_bios_boot() writes. */
int mssys_check_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset);

/* Same for an NTFS partition: Windows 7 MBR (type 0x07, active) + ms-sys NTFS boot record. */
int mssys_write_ntfs_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset);
int mssys_check_ntfs_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset);

/* Open `path` with `flags` via /usr/libexec/authopen (admin prompt). Returns fd or -1. */
int muffin_authopen(const char *path, int flags);

#endif
