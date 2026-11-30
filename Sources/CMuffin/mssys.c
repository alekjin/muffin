/* MUFFIN glue around ms-sys (GPLv2+), following Rufus' WriteMBR()/WritePBR() for bootmgr on FAT32. */
#include <stdio.h>
#include <stdint.h>

#include "file.h"
#include "br.h"
#include "fat32.h"
#include "ntfs.h"
#include "include/cmuffin.h"

int mssys_write_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE* fp = (FILE*)&fake;
	const uint8_t active = 0x80, fat32_lba = 0x0C;
	int i;

	set_bytes_per_sector(sector_size);
	if (!write_win7_mbr(fp))
		return -1;
	/* First MBR partition entry: boot indicator and type */
	if (!write_data(fp, 0x1BE, &active, 1) || !write_data(fp, 0x1C2, &fat32_lba, 1))
		return -2;

	fake._offset = partition_offset;
	for (i = 0; i < 2; i++) {
		if (!is_fat_32_fs(fp))
			return -3;
		if (!write_fat_32_pe_br(fp, 1))
			return -4;
		fake._offset += 6 * (uint64_t)sector_size;
	}
	return 0;
}

int mssys_check_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE* fp = (FILE*)&fake;
	const uint8_t active = 0x80;

	set_bytes_per_sector(sector_size);
	if (!is_win7_mbr(fp) || !contains_data(fp, 0x1BE, &active, 1))
		return 0;
	fake._offset = partition_offset;
	/* Like entire_fat_32_pe_br_matches(), but the 0x52 blob runs into the FSInfo
	   sector, whose free/next cluster fields (0x3E8-0x3EF) change on every mount. */
	{
		#include "br_fat32_0x0.h"
		#include "br_fat32pe_0x52.h"
		#include "br_fat32pe_0x3f0.h"
		#include "br_fat32pe_0x1800.h"
		return contains_data(fp, 0x0, br_fat32_0x0, sizeof(br_fat32_0x0)) &&
			contains_data(fp, 0x52, br_fat32pe_0x52, 0x3E8 - 0x52) &&
			contains_data(fp, 0x3f0, br_fat32pe_0x3f0, sizeof(br_fat32pe_0x3f0)) &&
			contains_data(fp, 0x1800, br_fat32pe_0x1800, sizeof(br_fat32pe_0x1800));
	}
}

/* NTFS variant (Rufus: Windows 7 MBR + NTFS boot record from ms-sys). The 0x54 blob
   spans the 16 reserved $Boot sectors that mkntfs leaves for boot code. */
int mssys_write_ntfs_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE* fp = (FILE*)&fake;
	const uint8_t active = 0x80, ntfs_type = 0x07;

	set_bytes_per_sector(sector_size);
	if (!write_win7_mbr(fp))
		return -1;
	if (!write_data(fp, 0x1BE, &active, 1) || !write_data(fp, 0x1C2, &ntfs_type, 1))
		return -2;
	fake._offset = partition_offset;
	if (!is_ntfs_fs(fp))
		return -3;
	return write_ntfs_br(fp) ? 0 : -4;
}

int mssys_check_ntfs_bios_boot(int fd, uint32_t sector_size, uint64_t partition_offset)
{
	FAKE_FD fake = { (void*)(intptr_t)fd, 0 };
	FILE* fp = (FILE*)&fake;
	const uint8_t active = 0x80;

	set_bytes_per_sector(sector_size);
	if (!is_win7_mbr(fp) || !contains_data(fp, 0x1BE, &active, 1))
		return 0;
	fake._offset = partition_offset;
	return entire_ntfs_br_matches(fp);
}
