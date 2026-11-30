/******************************************************************
    Copyright (C) 2009  Henrik Carlqvist
    Modified for Rufus/Windows (C) 2011-2019  Pete Batard
    Modified for MUFFIN/macOS (POSIX pread/pwrite) 2026

    This program is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.
******************************************************************/
/*
 * Rufus' file.c, with the Win32 HANDLE I/O (SetFilePointerEx/ReadFile/WriteFile)
 * replaced by POSIX pread/pwrite on a file descriptor. The sector-aligned
 * read-modify-write logic is unchanged, which raw devices (/dev/rdiskN) need.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>

#include "file.h"

extern unsigned long ulBytesPerSector;

int64_t write_sectors(void *hDrive, uint64_t SectorSize,
                      uint64_t StartSector, uint64_t nSectors,
                      const void *pBuf)
{
   int fd = (int)(intptr_t)hDrive;
   ssize_t n = pwrite(fd, pBuf, (size_t)(nSectors * SectorSize), (off_t)(StartSector * SectorSize));
   return (n == (ssize_t)(nSectors * SectorSize)) ? (int64_t)n : -1;
}

int64_t read_sectors(void *hDrive, uint64_t SectorSize,
                     uint64_t StartSector, uint64_t nSectors,
                     void *pBuf)
{
   int fd = (int)(intptr_t)hDrive;
   ssize_t n = pread(fd, pBuf, (size_t)(nSectors * SectorSize), (off_t)(StartSector * SectorSize));
   return (n == (ssize_t)(nSectors * SectorSize)) ? (int64_t)n : -1;
}

/*
* The following calls use a hijacked fp that contains:
* fp->_handle: a file descriptor (cast to a pointer)
* fp->_offset: a byte offset
*/

int contains_data(FILE *fp, uint64_t Position,
	const void *pData, uint64_t Len)
{
   int r = 0;
   unsigned char *aucBuf = malloc(MAX_DATA_LEN);

   if(aucBuf == NULL)
      return 0;
   if(read_data(fp, Position, aucBuf, Len) && memcmp(pData, aucBuf, (size_t)Len) == 0)
      r = 1;
   free(aucBuf);
   return r;
} /* contains_data */

int read_data(FILE *fp, uint64_t Position,
              void *pData, uint64_t Len)
{
   int r = 0;
   unsigned char *aucBuf = malloc(MAX_DATA_LEN);
   FAKE_FD* fd = (FAKE_FD*)fp;
   uint64_t StartSector, EndSector, NumSectors;

   if (aucBuf == NULL)
      return 0;

   Position += fd->_offset;
   StartSector = Position/ulBytesPerSector;
   EndSector   = (Position+Len+ulBytesPerSector -1)/ulBytesPerSector;
   NumSectors  = EndSector - StartSector;

   if((NumSectors*ulBytesPerSector) > MAX_DATA_LEN || Len > 0xFFFFFFFFUL)
      goto out;
   if(read_sectors(fd->_handle, ulBytesPerSector, StartSector, NumSectors, aucBuf) <= 0)
      goto out;
   memcpy(pData, &aucBuf[Position - StartSector*ulBytesPerSector], (size_t)Len);
   r = 1;
out:
   free(aucBuf);
   return r;
}  /* read_data */

/* May read/write the same sector many times, but compatible with existing ms-sys */
int write_data(FILE *fp, uint64_t Position,
               const void *pData, uint64_t Len)
{
   int r = 0;
   unsigned char *aucBuf = malloc(MAX_DATA_LEN);
   FAKE_FD* fd = (FAKE_FD*)fp;
   uint64_t StartSector, EndSector, NumSectors;

   if (aucBuf == NULL)
      return 0;

   Position += fd->_offset;
   StartSector = Position/ulBytesPerSector;
   EndSector   = (Position+Len+ulBytesPerSector-1)/ulBytesPerSector;
   NumSectors  = EndSector - StartSector;

   if((NumSectors*ulBytesPerSector) > MAX_DATA_LEN || Len > 0xFFFFFFFFUL)
      goto out;
   /* Data to write may not be aligned on a sector boundary => read into a sector buffer first */
   if(read_sectors(fd->_handle, ulBytesPerSector, StartSector, NumSectors, aucBuf) <= 0)
      goto out;
   memcpy(&aucBuf[Position - StartSector*ulBytesPerSector], pData, (size_t)Len);
   if(write_sectors(fd->_handle, ulBytesPerSector, StartSector, NumSectors, aucBuf) <= 0)
      goto out;
   r = 1;
out:
   free(aucBuf);
   return r;
} /* write_data */
