/*
 * MUFFIN glue around libwim (wimlib 1.14.5, GPLv3+/LGPLv3+).
 * Runs in-process so MUFFIN needs no external `wimlib-imagex` binary or Homebrew.
 */
#include "config.h"

#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

#include "wimlib.h"
#include "include/cwim.h"

static pthread_once_t cwim_init_once = PTHREAD_ONCE_INIT;

static void cwim_do_init(void)
{
	wimlib_global_init(0);
	wimlib_set_print_errors(false);
}

static void ensure_init(void)
{
	pthread_once(&cwim_init_once, cwim_do_init);
}

static void set_err(char *buf, int len, const char *msg)
{
	if (!buf || len <= 0)
		return;
	snprintf(buf, (size_t)len, "%s", msg ? msg : "unknown wimlib error");
}

static int fail_wim(int ret, char *err_buf, int err_len)
{
	set_err(err_buf, err_len, wimlib_get_error_string((enum wimlib_error_code)ret));
	return -1;
}

int cwim_image_count(const char *wim_path, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, 0, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	struct wimlib_wim_info info;
	r = wimlib_get_wim_info(wim, &info);
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return (int)info.image_count;
}

int cwim_get_property(const char *wim_path, int image_index, const char *prop_name,
                      char *out_buf, int out_len, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, 0, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	const char *val = wimlib_get_image_property(wim, image_index, prop_name);
	int found = 0;
	if (val && *val) {
		snprintf(out_buf, (size_t)out_len, "%s", val);
		found = 1;
	} else if (out_buf && out_len > 0) {
		out_buf[0] = '\0';
	}
	wimlib_free(wim);
	return found;
}

struct split_ctx {
	cwim_progress progress;
	void *user;
	volatile int *cancel;
	uint64_t split_base;
	uint64_t split_total;
};

static enum wimlib_progress_status split_prog(enum wimlib_progress_msg msg_type,
                                              union wimlib_progress_info *info,
                                              void *progctx)
{
	struct split_ctx *ctx = (struct split_ctx *)progctx;
	if (ctx->cancel && *ctx->cancel)
		return WIMLIB_PROGRESS_STATUS_ABORT;
	if (!ctx->progress || !info)
		return WIMLIB_PROGRESS_STATUS_CONTINUE;

	switch (msg_type) {
	case WIMLIB_PROGRESS_MSG_SPLIT_BEGIN_PART:
		ctx->split_base = info->split.completed_bytes;
		ctx->split_total = info->split.total_bytes;
		ctx->progress(ctx->user, ctx->split_base, ctx->split_total);
		break;
	case WIMLIB_PROGRESS_MSG_WRITE_STREAMS: {
		uint64_t done = ctx->split_base + info->write_streams.completed_compressed_bytes;
		if (ctx->split_total > 0 && done > ctx->split_total)
			done = ctx->split_total;
		ctx->progress(ctx->user, done, ctx->split_total);
		break;
	}
	case WIMLIB_PROGRESS_MSG_SPLIT_END_PART:
		ctx->split_base = info->split.completed_bytes;
		ctx->split_total = info->split.total_bytes;
		ctx->progress(ctx->user, ctx->split_base, ctx->split_total);
		break;
	default:
		break;
	}
	return WIMLIB_PROGRESS_STATUS_CONTINUE;
}

int cwim_split(const char *wim_path, const char *swm_path, uint64_t part_size,
               cwim_progress progress, void *user, volatile int *cancel,
               char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, 0, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);

	struct split_ctx ctx = { progress, user, cancel, 0, 0 };
	wimlib_register_progress_function(wim, split_prog, &ctx);
	r = wimlib_split(wim, swm_path, part_size, 0);
	wimlib_free(wim);
	if (r == WIMLIB_ERR_ABORTED_BY_PROGRESS) {
		set_err(err_buf, err_len, "Cancelled");
		return -ECANCELED;
	}
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}

int cwim_add_file(const char *wim_path, int image_index, const char *src_path,
                  const char *wim_dest_path, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, WIMLIB_OPEN_FLAG_WRITE_ACCESS, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);

	struct wimlib_update_command cmd;
	memset(&cmd, 0, sizeof(cmd));
	cmd.op = WIMLIB_UPDATE_OP_ADD;
	cmd.add.fs_source_path = (wimlib_tchar *)src_path;
	cmd.add.wim_target_path = (wimlib_tchar *)wim_dest_path;
	cmd.add.config_file = NULL;
	cmd.add.add_flags = WIMLIB_ADD_FLAG_NO_ACLS;

	r = wimlib_update_image(wim, image_index, &cmd, 1, 0);
	/* Like Rufus: compact in place, so boot.wim stays the size (and one extent) it was. */
	if (r == 0)
		r = wimlib_overwrite(wim, WIMLIB_WRITE_FLAG_IGNORE_READONLY_FLAG | WIMLIB_WRITE_FLAG_UNSAFE_COMPACT, 0);
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}

int cwim_capture(const char *src_dir, const char *wim_path, const char *name,
                 int compress_none, int append, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r;
	if (append) {
		r = wimlib_open_wim(wim_path, WIMLIB_OPEN_FLAG_WRITE_ACCESS, &wim);
	} else {
		enum wimlib_compression_type ctype = compress_none ? WIMLIB_COMPRESSION_TYPE_NONE : WIMLIB_COMPRESSION_TYPE_LZX;
		r = wimlib_create_new_wim(ctype, &wim);
	}
	if (r != 0)
		return fail_wim(r, err_buf, err_len);

	r = wimlib_add_image(wim, src_dir, name, NULL, WIMLIB_ADD_FLAG_NO_ACLS);
	if (r == 0) {
		if (append)
			r = wimlib_overwrite(wim, WIMLIB_WRITE_FLAG_IGNORE_READONLY_FLAG, 0);
		else
			r = wimlib_write(wim, wim_path, WIMLIB_ALL_IMAGES, 0, 0);
	}
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}

int cwim_set_property(const char *wim_path, int image_index, const char *prop_name,
                      const char *value, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, WIMLIB_OPEN_FLAG_WRITE_ACCESS, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	r = wimlib_set_image_property(wim, image_index, prop_name, value);
	if (r == 0)
		r = wimlib_overwrite(wim, WIMLIB_WRITE_FLAG_IGNORE_READONLY_FLAG, 0);
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}

int cwim_extract_file(const char *wim_path, int image_index, const char *wim_file_path,
                      const char *dest_dir, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, 0, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	const char *paths[] = { wim_file_path };
	r = wimlib_extract_paths(wim, image_index, dest_dir, paths, 1,
	                         WIMLIB_EXTRACT_FLAG_NO_PRESERVE_DIR_STRUCTURE);
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}

int cwim_verify(const char *wim_path, const char *ref_glob, char *err_buf, int err_len)
{
	ensure_init();
	WIMStruct *wim = NULL;
	int r = wimlib_open_wim(wim_path, WIMLIB_OPEN_FLAG_CHECK_INTEGRITY, &wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	if (ref_glob && *ref_glob) {
		const char *globs[] = { ref_glob };
		r = wimlib_reference_resource_files(wim, globs, 1,
		                                    WIMLIB_REF_FLAG_GLOB_ENABLE, 0);
	}
	if (r == 0)
		r = wimlib_verify_wim(wim, 0);
	wimlib_free(wim);
	if (r != 0)
		return fail_wim(r, err_buf, err_len);
	return 0;
}
