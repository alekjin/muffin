#ifndef CWIM_H
#define CWIM_H

#include <stdint.h>

typedef void (*cwim_progress)(void *user, uint64_t completed, uint64_t total);

/* Number of images in a WIM file, or -1 on error (message in err_buf). */
int cwim_image_count(const char *wim_path, char *err_buf, int err_len);

/* Read an image property (e.g. "WINDOWS/VERSION/BUILD", "WINDOWS/LANGUAGES/DEFAULT").
   Returns 1 if found, 0 if absent, -1 on error. */
int cwim_get_property(const char *wim_path, int image_index, const char *prop_name,
                      char *out_buf, int out_len, char *err_buf, int err_len);

/* Split a WIM into .swm parts of `part_size` bytes.
   Returns 0 on success, -ECANCELED if aborted via *cancel, or -1 on error. */
int cwim_split(const char *wim_path, const char *swm_path, uint64_t part_size,
               cwim_progress progress, void *user, volatile int *cancel,
               char *err_buf, int err_len);

/* Add or replace a single file in a WIM image in-place. Returns 0 on success, -1 on error. */
int cwim_add_file(const char *wim_path, int image_index, const char *src_path,
                  const char *wim_dest_path, char *err_buf, int err_len);

/* Capture (or append if append != 0) a directory tree into a WIM image (used by tests). */
int cwim_capture(const char *src_dir, const char *wim_path, const char *name,
                 int compress_none, int append, char *err_buf, int err_len);

/* Set an image property in-place (used by tests). */
int cwim_set_property(const char *wim_path, int image_index, const char *prop_name,
                      const char *value, char *err_buf, int err_len);

/* Extract a single file from a WIM image into dest_dir (preserving filename only). */
int cwim_extract_file(const char *wim_path, int image_index, const char *wim_file_path,
                      const char *dest_dir, char *err_buf, int err_len);

/* Verify a WIM or split WIM (pass ref_glob = NULL for standalone, or e.g. "/path/install*.swm"). */
int cwim_verify(const char *wim_path, const char *ref_glob, char *err_buf, int err_len);

#endif
