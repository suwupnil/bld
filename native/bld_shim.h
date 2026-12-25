#ifndef BLD_SHIM_H
#define BLD_SHIM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * Constants & Limits
 * ========================================================================== */

#define BLD_SHIM_ABI_VERSION 1u
#define BLD_STREAM_BUF_SIZE  (256u * 1024u)
#define BLD_DIAG_MAX_LEN     16384u
#define BLD_TOOL_PATH_MAX    512u
#define BLD_ENTRY_PATH_MAX   1024u
#define BLD_AEA_MIN_PW_LEN   17u

/* ============================================================================
 * Error Codes (0 = success, negative = explicit failure)
 * ========================================================================== */

enum bld_err {
    BLD_OK                   =   0,
    BLD_ERR_INVALID_ARG      =  -1,
    BLD_ERR_IO               =  -2,
    BLD_ERR_ARCHIVE          =  -3,
    BLD_ERR_BAD_PASSWORD     =  -4,
    BLD_ERR_PASSWORD_SHORT   =  -5,
    BLD_ERR_UNSUPPORTED      =  -6,
    BLD_ERR_MISSING_TOOL     =  -7,
    BLD_ERR_ZIP_SLIP         =  -8,
    BLD_ERR_CANCELLED        =  -9,
    BLD_ERR_TIMEOUT          = -10,
    BLD_ERR_CORRUPT          = -11,
    BLD_ERR_EXEC             = -12,
    BLD_ERR_IDENTITY_CHANGED = -13,
    BLD_ERR_NOMEM            = -14,
    BLD_ERR_NOT_FOUND        = -15,
    BLD_ERR_PARTIAL          = -16
};

/* ============================================================================
 * Format & Encryption IDs
 * ========================================================================== */

enum bld_format {
    BLD_FMT_AUTO    =  0,
    BLD_FMT_ZIP     =  1,
    BLD_FMT_TAR     =  2,
    BLD_FMT_TAR_GZ  =  3,
    BLD_FMT_TAR_BZ2 =  4,
    BLD_FMT_TAR_XZ  =  5,
    BLD_FMT_GZ      =  6,
    BLD_FMT_BZ2     =  7,
    BLD_FMT_XZ      =  8,
    BLD_FMT_LZ4     =  9,
    BLD_FMT_BR      = 10,
    BLD_FMT_LZFSE   = 11,
    BLD_FMT_LZMA    = 12,
    BLD_FMT_LZIP    = 13,
    BLD_FMT_XAR     = 14,
    BLD_FMT_ISO9660 = 15,
    BLD_FMT_7Z      = 16,
    BLD_FMT_TAR_ZST = 17,
    BLD_FMT_ZST     = 18,
    BLD_FMT_RAR     = 19,
    BLD_FMT_AAR     = 20,
    BLD_FMT_AEA     = 21,
    BLD_FMT_DMG     = 22
};

enum bld_enc_mode {
    BLD_ENC_NONE       = 0,
    BLD_ENC_AES256_ZIP = 1,
    BLD_ENC_AEA_SCRYPT = 2,
    BLD_ENC_AES256_7Z  = 3,
    BLD_ENC_AES256_DMG = 4
};

enum bld_tool_id {
    BLD_TOOL_7ZZ    = 0,
    BLD_TOOL_7Z     = 1,
    BLD_TOOL_ZSTD   = 2,
    BLD_TOOL_BROTLI = 3,
    BLD_TOOL_LZ4    = 4,
    BLD_TOOL_XZ     = 5,
    BLD_TOOL_UNRAR  = 6,
    BLD_TOOL_LZIP   = 7,
    BLD_TOOL_COUNT  = 8
};

/* ============================================================================
 * Callbacks (return 0 to continue, nonzero to cancel cleanly)
 * ========================================================================== */

typedef int32_t (*bld_progress_fn)(
    void       *ctx,
    uint64_t    done,
    uint64_t    total,
    const char *current_name
);

typedef int32_t (*bld_cancel_fn)(void *ctx);

/* ============================================================================
 * Flat ABI Structs (zero libarchive / ObjC types exposed)
 * ========================================================================== */

typedef struct bld_entry {
    char     path[BLD_ENTRY_PATH_MAX];
    int64_t  size;
    int64_t  packed_size;
    int64_t  mtime;
    uint32_t mode;
    int32_t  is_dir;
    int32_t  is_encrypted;
    int32_t  is_symlink;
    char     link_target[BLD_ENTRY_PATH_MAX];
} bld_entry;

typedef int32_t (*bld_entry_fn)(void *ctx, const bld_entry *entry);

typedef struct bld_create_opts {
    int32_t         format;
    int32_t         level;              /* 0=Store, 1=Fastest .. 5=Ultra */
    int32_t         encrypt_mode;       /* enum bld_enc_mode */
    int32_t         strip_mac_metadata; /* 1 to skip ._*, .DS_Store, __MACOSX/, xattrs */
    int32_t         verify_after;       /* 1 to run integrity verify immediately after create */
    const char     *password;           /* NULL or empty = unencrypted; never logged or in argv */
    bld_progress_fn progress_cb;
    void           *progress_ctx;
} bld_create_opts;

typedef struct bld_extract_opts {
    int32_t         format;             /* BLD_FMT_AUTO or explicit */
    int32_t         strip_mac_metadata;
    int32_t         overwrite;          /* 1 to replace existing regular files */
    const char     *password;           /* NULL or empty if unencrypted */
    bld_progress_fn progress_cb;
    void           *progress_ctx;
} bld_extract_opts;

typedef struct bld_archive_stats {
    uint64_t entry_count;
    uint64_t dir_count;
    uint64_t file_count;
    uint64_t symlink_count;
    uint64_t encrypted_count;
    uint64_t total_bytes;
    uint64_t packed_bytes;
    uint64_t skipped_mac_meta;
    uint64_t rejected_paths;
    uint32_t checksum_fnv32;
    uint32_t reserved;
} bld_archive_stats;

typedef struct bld_tool_info {
    int32_t tool_id;
    int32_t found;
    char    name[32];
    char    path[BLD_TOOL_PATH_MAX];
    char    version[128];
} bld_tool_info;

typedef struct bld_file_identity {
    uint64_t dev;
    uint64_t ino;
    int64_t  size;
    int64_t  mtime_sec;
    int64_t  mtime_nsec;
    uint32_t mode;
    uint32_t valid;
} bld_file_identity;

typedef struct bld_exec_result {
    int32_t  rc;          /* BLD_OK, BLD_ERR_EXEC, BLD_ERR_TIMEOUT, BLD_ERR_CANCELLED, etc. */
    int32_t  exit_code;   /* child exit status if exited normally, else -1 */
    int32_t  term_signal; /* terminating signal if signalled, else 0 */
    int32_t  timed_out;
    int32_t  cancelled;
    uint64_t duration_ms;
} bld_exec_result;

/* ============================================================================
 * Diagnostics (thread-safe, copyable, never stores passwords)
 * ========================================================================== */

void     bld_diag_clear(void);
void     bld_diag_append(const char *msg);
void     bld_diag_set_error(const char *context, int32_t err_code, const char *detail);
size_t   bld_diag_copy(char *dst, size_t dst_cap);
size_t   bld_diag_last_error(char *dst, size_t dst_cap);
const char *bld_err_name(int32_t err_code);
uint32_t bld_shim_abi_version(void);

/* ============================================================================
 * Platform Helpers (shim_platform.c)
 * ========================================================================== */

/* Zero-shell posix_spawn runner. Password/secret data goes ONLY via stdin_data pipe. */
int32_t bld_exec_argv(
    const char      *const *argv,
    size_t           argc,
    const uint8_t   *stdin_data,
    size_t           stdin_len,
    char            *stdout_buf,
    size_t           stdout_cap,
    size_t          *stdout_len_out,
    char            *stderr_buf,
    size_t           stderr_cap,
    size_t          *stderr_len_out,
    uint32_t         timeout_ms,
    bld_cancel_fn    cancel_cb,
    void            *cancel_ctx,
    bld_exec_result *result_out
);

/* Write secret bytes to a new mode-0600 temp file (for /usr/bin/aa & /usr/bin/aea). */
int32_t bld_secret_tmpfile_create(const char *secret, char *path_out, size_t path_cap);
void    bld_secret_tmpfile_destroy(const char *path);

/* Runtime probe for optional tools: 7zz, 7z, zstd, brotli, lz4, xz, unrar, lzip. */
int32_t bld_tool_probe_one(int32_t tool_id, bld_tool_info *out);
int32_t bld_tool_probe_all(bld_tool_info *out_array, size_t max_count);
int32_t bld_tool_find_path(int32_t tool_id, char *path_out, size_t path_cap);

/* Path safety & macOS metadata helpers. */
int32_t bld_path_is_safe_extract(const char *raw_path, size_t raw_len);
int32_t bld_symlink_target_is_safe(const char *entry_path, const char *link_target);
int32_t bld_is_mac_metadata_path(const char *path);

/* Safe byte-split (.001, .002, ...) and rejoin streaming writer (256 KB buffer). */
int32_t bld_split_file(
    const char      *src_path,
    uint64_t         part_size,
    const char      *out_prefix,
    uint32_t        *parts_written_out,
    bld_progress_fn  progress_cb,
    void            *progress_ctx
);

int32_t bld_rejoin_files(
    const char      *first_part_path,
    const char      *dst_path,
    uint64_t        *bytes_written_out,
    bld_progress_fn  progress_cb,
    void            *progress_ctx
);

/* lstat identity check + /usr/bin/trash safe move-to-trash. */
int32_t bld_file_lstat_identity(const char *path, bld_file_identity *out);
int32_t bld_trash_if_unchanged(const char *path, const bld_file_identity *expected);

/* ============================================================================
 * Archive & Raw Stream Engine (shim_archive.c)
 * ========================================================================== */

const char *bld_libarchive_version(void);

/* Create an archive from an array of input file/directory paths. */
int32_t bld_archive_create(
    const char             *archive_path,
    const char             *const *input_paths,
    size_t                  input_count,
    const bld_create_opts  *opts,
    bld_archive_stats      *stats_out
);

/* Explicit libarchive-only path (enforces BLD_ERR_UNSUPPORTED for encrypted 7z). */
int32_t bld_archive_create_libarchive(
    const char             *archive_path,
    const char             *const *input_paths,
    size_t                  input_count,
    const bld_create_opts  *opts,
    bld_archive_stats      *stats_out
);

/* List archive entries via bounded callback (never buffers whole archive). */
int32_t bld_archive_list(
    const char        *archive_path,
    int32_t            format,
    const char        *password,
    bld_entry_fn       entry_cb,
    void              *entry_ctx,
    bld_archive_stats *stats_out
);

/* Extract all or selected paths (target_paths == NULL || target_count == 0 -> all). */
int32_t bld_archive_extract(
    const char              *archive_path,
    const char              *dest_dir,
    const char              *const *target_paths,
    size_t                   target_count,
    const bld_extract_opts  *opts,
    bld_archive_stats       *stats_out
);

/* Full read + checksum integrity verification without writing files to disk. */
int32_t bld_archive_verify(
    const char        *archive_path,
    int32_t            format,
    const char        *password,
    bld_progress_fn    progress_cb,
    void              *progress_ctx,
    bld_archive_stats *stats_out
);

/* Raw single-stream compress / decompress (gz, bz2, xz, lzip, lz4, br, lzfse, lzma, zst). */
int32_t bld_stream_compress(
    const char      *src_path,
    const char      *dst_path,
    int32_t          format,
    int32_t          level,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
);

int32_t bld_stream_decompress(
    const char      *src_path,
    const char      *dst_path,
    int32_t          format,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
);

/* Convenience flat wrappers for simple Blood FFI callers. */
int32_t bld_archive_list_count(const char *archive_path, const char *password, int64_t *count_out);
int32_t bld_archive_verify_simple(const char *archive_path, const char *password);
int32_t bld_archive_create_simple(
    const char *archive_path,
    const char *input_path,
    int32_t     format,
    int32_t     level,
    int32_t     encrypt_mode,
    int32_t     strip_mac_metadata,
    const char *password
);
int32_t bld_archive_extract_simple(
    const char *archive_path,
    const char *dest_dir,
    int32_t     strip_mac_metadata,
    int32_t     overwrite,
    const char *password
);

#ifdef __cplusplus
}
#endif

#endif /* BLD_SHIM_H */
