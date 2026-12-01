#ifndef CEXT2_H
#define CEXT2_H

#include <stdint.h>

/*
 * Format the `size` bytes at `offset` of the open device `fd` as ext2, ext3 or ext4
 * (`version` 2, 3 or 4), like Rufus' FormatExtFs(). With `persistence_conf`, also
 * create /persistence.conf ("/ union") for Debian Live persistence.
 * `block_size` 0 picks the mke2fs default for the volume size.
 * Returns 0 on success, otherwise a libext2fs error code; `err` gets a message.
 */
long cext2_format(int fd, uint64_t offset, uint64_t size, uint32_t sector_size, uint32_t block_size,
                  int version, const char *label, int persistence_conf, char *err, int err_len);

#endif
