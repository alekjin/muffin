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

/* FreeDOS: Windows 7 MBR, partition 1 active FAT32 LBA, ms-sys FreeDOS FAT32 boot record. */
int mssys_write_freedos_boot(int fd, uint32_t sector_size, uint64_t partition_offset);
int mssys_check_freedos_boot(int fd, uint32_t sector_size, uint64_t partition_offset);

/* GRUB 2 for BIOS: GRUB MBR + core.img right after it (must end before the first partition). */
int muffin_write_grub2(int fd, uint32_t sector_size, uint64_t partition_offset, const uint8_t *core, uint32_t core_len);
int muffin_check_grub2(int fd, uint32_t sector_size);

/* Syslinux for BIOS on FAT32. Write /ldlinux.sys as ldlinux_sys followed by the 1 KB ADV from
   muffin_syslinux_adv() first; this maps, patches and rewrites it, then writes the boot sector
   and the Syslinux MBR. `subdir` is the directory holding syslinux.cfg ("/isolinux"). */
void muffin_syslinux_adv(uint8_t *out);
int muffin_syslinux_install(int fd, uint32_t sector_size, uint64_t partition_offset,
                            const uint8_t *ldlinux_sys, uint32_t sys_len, const uint8_t *ldlinux_bss, uint32_t bss_len,
                            const char *subdir);
int muffin_check_syslinux(int fd, uint32_t sector_size);

/* Open `path` with `flags` via /usr/libexec/authopen (admin prompt). Returns fd or -1. */
int muffin_authopen(const char *path, int flags);

#endif
