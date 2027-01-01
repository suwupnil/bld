/*
 * Windows stub shim for bld.
 *
 * The full archive/platform backend is POSIX-only (libarchive + posix_spawn).
 * This translation unit provides every symbol declared in bld_shim.h so the
 * Blood CLI links on Windows, but every archive/platform operation returns
 * BLD_ERR_UNSUPPORTED. Pure in-Blood logic (path safety, format detection,
 * size formatting, NDJSON) still works because it lives in src/core.blood.
 *
 * A native Win32 backend (libarchive via vcpkg + CreateProcess) is a
 * follow-up; see docs/ for the roadmap.
 */

#include "bld_shim.h"
#include <string.h>
#include <stdio.h>

uint32_t bld_shim_abi_version(void) {
    return BLD_SHIM_ABI_VERSION;
}

const char *bld_err_name(int32_t err_code) {
    switch (err_code) {
        case BLD_OK:                   return "OK";
        case BLD_ERR_INVALID_ARG:      return "INVALID_ARG";
        case BLD_ERR_IO:               return "IO";
        case BLD_ERR_ARCHIVE:          return "ARCHIVE";
        case BLD_ERR_BAD_PASSWORD:     return "BAD_PASSWORD";
        case BLD_ERR_PASSWORD_SHORT:   return "PASSWORD_SHORT";
        case BLD_ERR_UNSUPPORTED:      return "UNSUPPORTED";
        case BLD_ERR_MISSING_TOOL:     return "MISSING_TOOL";
        case BLD_ERR_ZIP_SLIP:         return "ZIP_SLIP";
        case BLD_ERR_CANCELLED:        return "CANCELLED";
        case BLD_ERR_TIMEOUT:          return "TIMEOUT";
        case BLD_ERR_CORRUPT:          return "CORRUPT";
        case BLD_ERR_EXEC:             return "EXEC";
        case BLD_ERR_IDENTITY_CHANGED: return "IDENTITY_CHANGED";
        case BLD_ERR_NOMEM:            return "NOMEM";
        case BLD_ERR_NOT_FOUND:        return "NOT_FOUND";
        case BLD_ERR_PARTIAL:          return "PARTIAL";
        default:                       return "UNKNOWN";
    }
}

void bld_diag_clear(void) { }
void bld_diag_append(const char *msg) { (void)msg; }

void bld_diag_set_error(const char *context, int32_t err_code, const char *detail) {
    (void)context; (void)err_code; (void)detail;
}

size_t bld_diag_copy(char *dst, size_t dst_cap) {
    if (dst && dst_cap > 0) { dst[0] = '\0'; }
    (void)dst_cap;
    return 0;
}

size_t bld_diag_last_error(char *dst, size_t dst_cap) {
    if (dst && dst_cap > 0) { dst[0] = '\0'; }
    (void)dst_cap;
    return 0;
}

int32_t bld_exec_argv(
    const char *const *argv, size_t argc,
    const uint8_t *stdin_data, size_t stdin_len,
    char *stdout_buf, size_t stdout_cap, size_t *stdout_len_out,
    char *stderr_buf, size_t stderr_cap, size_t *stderr_len_out,
    uint32_t timeout_ms, bld_cancel_fn cancel_cb, void *cancel_ctx,
    bld_exec_result *result_out
) {
    (void)argv; (void)argc; (void)stdin_data; (void)stdin_len;
    (void)stdout_buf; (void)stdout_cap; (void)stderr_buf; (void)stderr_cap;
    (void)timeout_ms; (void)cancel_cb; (void)cancel_ctx;
    if (stdout_len_out) *stdout_len_out = 0;
    if (stderr_len_out) *stderr_len_out = 0;
    if (result_out) {
        memset(result_out, 0, sizeof(*result_out));
        result_out->rc = BLD_ERR_UNSUPPORTED;
        result_out->exit_code = -1;
    }
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_secret_tmpfile_create(const char *secret, char *path_out, size_t path_cap) {
    (void)secret; (void)path_out; (void)path_cap;
    return BLD_ERR_UNSUPPORTED;
}

void bld_secret_tmpfile_destroy(const char *path) { (void)path; }

int32_t bld_tool_find_path(int32_t tool_id, char *path_out, size_t path_cap) {
    (void)tool_id;
    if (path_out && path_cap > 0) path_out[0] = '\0';
    return BLD_ERR_NOT_FOUND;
}

int32_t bld_tool_probe_one(int32_t tool_id, bld_tool_info *out) {
    if (!out) return BLD_ERR_INVALID_ARG;
    memset(out, 0, sizeof(*out));
    out->tool_id = tool_id;
    out->found = 0;
    return BLD_OK;
}

int32_t bld_tool_probe_all(bld_tool_info *out_array, size_t max_count) {
    if (!out_array || max_count == 0) return BLD_ERR_INVALID_ARG;
    for (size_t i = 0; i < max_count; i++) {
        (void)bld_tool_probe_one((int32_t)i, &out_array[i]);
    }
    return (int32_t)max_count;
}

static int is_ascii_alpha(unsigned char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

int32_t bld_path_is_safe_extract(const char *raw_path, size_t raw_len) {
    if (!raw_path || raw_len == 0) return 0;
    if (memchr(raw_path, '\0', raw_len) != NULL) return 0;
    if (raw_path[0] == '/' || raw_path[0] == '\\') return 0;
    if (raw_len >= 2u && is_ascii_alpha((unsigned char)raw_path[0]) && raw_path[1] == ':') return 0;
    for (size_t i = 0; i < raw_len; i++) {
        unsigned char c = (unsigned char)raw_path[i];
        if (c < 0x20u || c == 0x7fu) return 0;
    }
    size_t seg_start = 0;
    for (size_t i = 0; i <= raw_len; i++) {
        if (i == raw_len || raw_path[i] == '/' || raw_path[i] == '\\') {
            size_t seg_len = i - seg_start;
            if (seg_len == 2u && raw_path[seg_start] == '.' && raw_path[seg_start + 1u] == '.') return 0;
            seg_start = i + 1u;
        }
    }
    return 1;
}

static int path_depth_of_parent(const char *entry_path) {
    if (!entry_path || !entry_path[0]) return 0;
    size_t len = strlen(entry_path);
    while (len > 0 && entry_path[len - 1] == '/') len--;
    int depth = 0;
    size_t seg_start = 0;
    for (size_t i = 0; i <= len; i++) {
        if (i == len || entry_path[i] == '/') {
            size_t slen = i - seg_start;
            if (i < len) {
                if (slen == 0 || (slen == 1u && entry_path[seg_start] == '.')) { }
                else if (slen == 2u && entry_path[seg_start] == '.' && entry_path[seg_start + 1u] == '.') return -1;
                else depth++;
            }
            seg_start = i + 1u;
        }
    }
    return depth;
}

int32_t bld_symlink_target_is_safe(const char *entry_path, const char *link_target) {
    if (!entry_path || !link_target || !link_target[0]) return 0;
    size_t tlen = strlen(link_target);
    if (link_target[0] == '/' || link_target[0] == '\\') return 0;
    if (tlen >= 2u && is_ascii_alpha((unsigned char)link_target[0]) && link_target[1] == ':') return 0;
    for (size_t i = 0; i < tlen; i++) {
        unsigned char c = (unsigned char)link_target[i];
        if (c < 0x20u || c == 0x7fu) return 0;
    }
    int depth = path_depth_of_parent(entry_path);
    if (depth < 0) return 0;
    size_t seg_start = 0;
    for (size_t i = 0; i <= tlen; i++) {
        if (i == tlen || link_target[i] == '/' || link_target[i] == '\\') {
            size_t slen = i - seg_start;
            if (slen == 0 || (slen == 1u && link_target[seg_start] == '.')) { }
            else if (slen == 2u && link_target[seg_start] == '.' && link_target[seg_start + 1u] == '.') {
                depth--;
                if (depth < 0) return 0;
            } else depth++;
            seg_start = i + 1u;
        }
    }
    return 1;
}

int32_t bld_is_mac_metadata_path(const char *path) {
    if (!path || !path[0]) return 0;
    size_t len = strlen(path);
    while (len > 0 && (path[len - 1] == '/' || path[len - 1] == '\\')) len--;
    if (len == 0) return 0;
    size_t seg_start = 0;
    for (size_t i = 0; i <= len; i++) {
        if (i == len || path[i] == '/' || path[i] == '\\') {
            size_t slen = i - seg_start;
            const char *seg = path + seg_start;
            if (slen == 8u && memcmp(seg, "__MACOSX", 8u) == 0) return 1;
            if (i == len) {
                if (slen == 9u && memcmp(seg, ".DS_Store", 9u) == 0) return 1;
                if (slen >= 2u && seg[0] == '.' && seg[1] == '_') return 1;
            }
            seg_start = i + 1u;
        }
    }
    return 0;
}

int32_t bld_split_file(
    const char *src_path, uint64_t part_size, const char *out_prefix,
    uint32_t *parts_written_out, bld_progress_fn progress_cb, void *progress_ctx
) {
    (void)src_path; (void)part_size; (void)out_prefix;
    (void)progress_cb; (void)progress_ctx;
    if (parts_written_out) *parts_written_out = 0;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_rejoin_files(
    const char *first_part_path, const char *dst_path,
    uint64_t *bytes_written_out, bld_progress_fn progress_cb, void *progress_ctx
) {
    (void)first_part_path; (void)dst_path; (void)progress_cb; (void)progress_ctx;
    if (bytes_written_out) *bytes_written_out = 0;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_file_lstat_identity(const char *path, bld_file_identity *out) {
    (void)path;
    if (out) memset(out, 0, sizeof(*out));
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_trash_if_unchanged(const char *path, const bld_file_identity *expected) {
    (void)path; (void)expected;
    return BLD_ERR_UNSUPPORTED;
}

const char *bld_libarchive_version(void) {
    return "unsupported-on-windows";
}

int32_t bld_archive_create(
    const char *archive_path, const char *const *input_paths, size_t input_count,
    const bld_create_opts *opts, bld_archive_stats *stats_out
) {
    (void)archive_path; (void)input_paths; (void)input_count; (void)opts; (void)stats_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_create_libarchive(
    const char *archive_path, const char *const *input_paths, size_t input_count,
    const bld_create_opts *opts, bld_archive_stats *stats_out
) {
    (void)archive_path; (void)input_paths; (void)input_count; (void)opts; (void)stats_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_list(
    const char *archive_path, int32_t format, const char *password,
    bld_entry_fn entry_cb, void *entry_ctx, bld_archive_stats *stats_out
) {
    (void)archive_path; (void)format; (void)password;
    (void)entry_cb; (void)entry_ctx; (void)stats_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_extract(
    const char *archive_path, const char *dest_dir,
    const char *const *target_paths, size_t target_count,
    const bld_extract_opts *opts, bld_archive_stats *stats_out
) {
    (void)archive_path; (void)dest_dir; (void)target_paths; (void)target_count; (void)opts; (void)stats_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_verify(
    const char *archive_path, int32_t format, const char *password,
    bld_progress_fn progress_cb, void *progress_ctx, bld_archive_stats *stats_out
) {
    (void)archive_path; (void)format; (void)password;
    (void)progress_cb; (void)progress_ctx; (void)stats_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_stream_compress(
    const char *src_path, const char *dst_path, int32_t format, int32_t level,
    bld_progress_fn progress_cb, void *progress_ctx, uint64_t *bytes_out) {
    (void)src_path; (void)dst_path; (void)format; (void)level;
    (void)progress_cb; (void)progress_ctx; (void)bytes_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_stream_decompress(
    const char *src_path, const char *dst_path, int32_t format,
    bld_progress_fn progress_cb, void *progress_ctx, uint64_t *bytes_out) {
    (void)src_path; (void)dst_path; (void)format;
    (void)progress_cb; (void)progress_ctx; (void)bytes_out;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_list_count(const char *archive_path, const char *password, int64_t *count_out) {
    (void)archive_path; (void)password;
    if (count_out) *count_out = 0;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_verify_simple(const char *archive_path, const char *password) {
    (void)archive_path; (void)password;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_create_simple(
    const char *archive_path, const char *input_path,
    int32_t format, int32_t level, int32_t encrypt_mode,
    int32_t strip_mac_metadata, const char *password
) {
    (void)archive_path; (void)input_path;
    (void)format; (void)level; (void)encrypt_mode; (void)strip_mac_metadata; (void)password;
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_archive_extract_simple(
    const char *archive_path, const char *dest_dir,
    int32_t strip_mac_metadata, int32_t overwrite, const char *password
) {
    (void)archive_path; (void)dest_dir; (void)strip_mac_metadata; (void)overwrite; (void)password;
    return BLD_ERR_UNSUPPORTED;
}
