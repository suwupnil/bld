#include "bld_shim.h"
#include "bld_portable.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#if BLD_HAVE_LIBCOMPRESSION
#include <compression.h>
#endif

extern char **environ;

/* ============================================================================
 * Minimal ABI-Compatible Prototypes for System /usr/lib/libarchive.2.dylib
 * (macOS 27.3 SDK omits archive.h / archive_entry.h — zero Homebrew deps!)
 * ========================================================================== */

struct archive;
struct archive_entry;

#define ARCHIVE_EOF    1
#define ARCHIVE_OK     0
#define ARCHIVE_RETRY  (-10)
#define ARCHIVE_WARN   (-20)
#define ARCHIVE_FAILED (-25)
#define ARCHIVE_FATAL  (-30)

extern const char *archive_version_string(void);
extern int         archive_errno(struct archive *);
extern const char *archive_error_string(struct archive *);

extern struct archive *archive_read_new(void);
extern int             archive_read_support_filter_all(struct archive *);
extern int             archive_read_support_format_all(struct archive *);
extern int             archive_read_support_format_empty(struct archive *);
extern int             archive_read_support_format_raw(struct archive *);
extern int             archive_read_support_format_zip(struct archive *);
extern int             archive_read_support_format_tar(struct archive *);
extern int             archive_read_support_format_iso9660(struct archive *);
extern int             archive_read_support_format_xar(struct archive *);
extern int             archive_read_support_format_7zip(struct archive *);
extern int             archive_read_support_format_rar(struct archive *);
extern int             archive_read_support_format_rar5(struct archive *);
extern int             archive_read_support_filter_gzip(struct archive *);
extern int             archive_read_support_filter_bzip2(struct archive *);
extern int             archive_read_support_filter_xz(struct archive *);
extern int             archive_read_support_filter_lzma(struct archive *);
extern int             archive_read_support_filter_lzip(struct archive *);
extern int             archive_read_add_passphrase(struct archive *, const char *passphrase);
extern int             archive_read_open_filename(struct archive *, const char *filename, size_t block_size);
extern int             archive_read_next_header(struct archive *, struct archive_entry **);
extern ssize_t         archive_read_data(struct archive *, void *, size_t);
extern int             archive_read_data_block(struct archive *, const void **, size_t *, int64_t *);
extern int             archive_read_data_skip(struct archive *);
extern int             archive_read_close(struct archive *);
extern int             archive_read_free(struct archive *);
extern int64_t         archive_filter_bytes(struct archive *, int);

extern struct archive *archive_write_new(void);
extern int             archive_write_set_format_pax_restricted(struct archive *);
extern int             archive_write_set_format_zip(struct archive *);
extern int             archive_write_set_format_xar(struct archive *);
extern int             archive_write_set_format_iso9660(struct archive *);
extern int             archive_write_set_format_7zip(struct archive *);
extern int             archive_write_set_format_raw(struct archive *);
extern int             archive_write_add_filter_none(struct archive *);
extern int             archive_write_add_filter_gzip(struct archive *);
extern int             archive_write_add_filter_bzip2(struct archive *);
extern int             archive_write_add_filter_xz(struct archive *);
extern int             archive_write_add_filter_lzma(struct archive *);
extern int             archive_write_add_filter_lzip(struct archive *);
extern int             archive_write_set_format_option(struct archive *, const char *m, const char *o, const char *v);
extern int             archive_write_set_filter_option(struct archive *, const char *m, const char *o, const char *v);
extern int             archive_write_set_passphrase(struct archive *, const char *passphrase);
extern int             archive_write_set_bytes_in_last_block(struct archive *, int);
extern int             archive_write_open_filename(struct archive *, const char *filename);
extern int             archive_write_header(struct archive *, struct archive_entry *);
extern ssize_t         archive_write_data(struct archive *, const void *, size_t);
extern int             archive_write_finish_entry(struct archive *);
extern int             archive_write_close(struct archive *);
extern int             archive_write_free(struct archive *);

extern struct archive_entry *archive_entry_new(void);
extern void                  archive_entry_free(struct archive_entry *);
extern void                  archive_entry_copy_stat(struct archive_entry *, const struct stat *);
extern void                  archive_entry_set_pathname(struct archive_entry *, const char *);
extern void                  archive_entry_set_size(struct archive_entry *, int64_t);
extern void                  archive_entry_set_filetype(struct archive_entry *, unsigned int);
extern void                  archive_entry_set_perm(struct archive_entry *, mode_t);
extern void                  archive_entry_set_mtime(struct archive_entry *, time_t, long);
extern void                  archive_entry_set_symlink(struct archive_entry *, const char *);
extern const char           *archive_entry_pathname(struct archive_entry *);
extern int64_t               archive_entry_size(struct archive_entry *);
extern int                   archive_entry_size_is_set(struct archive_entry *);
extern time_t                archive_entry_mtime(struct archive_entry *);
extern mode_t                archive_entry_mode(struct archive_entry *);
extern unsigned int          archive_entry_filetype(struct archive_entry *);
extern const char           *archive_entry_symlink(struct archive_entry *);
extern int                   archive_entry_is_encrypted(struct archive_entry *);
extern int                   archive_entry_is_data_encrypted(struct archive_entry *);
extern int                   archive_entry_is_metadata_encrypted(struct archive_entry *);
extern void                  archive_entry_xattr_clear(struct archive_entry *);

/* ============================================================================
 * Helpers: Checksums, Errors, Format Detection, Level Mapping
 * ========================================================================== */

static uint32_t fnv1a_update(uint32_t h, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= (uint32_t)data[i];
        h *= 16777619u;
    }
    return h;
}

static int str_contains_ci(const char *hay, const char *needle) {
    if (!hay || !needle || !needle[0]) return 0;
    size_t nlen = strlen(needle);
    for (const char *p = hay; *p; p++) {
        size_t i = 0;
        while (i < nlen && p[i]) {
            unsigned char a = (unsigned char)p[i];
            unsigned char b = (unsigned char)needle[i];
            if (a >= 'A' && a <= 'Z') a = (unsigned char)(a + 32u);
            if (b >= 'A' && b <= 'Z') b = (unsigned char)(b + 32u);
            if (a != b) break;
            i++;
        }
        if (i == nlen) return 1;
    }
    return 0;
}

static int ends_with_ci(const char *s, const char *suffix) {
    if (!s || !suffix) return 0;
    size_t sl = strlen(s);
    size_t xl = strlen(suffix);
    if (sl < xl) return 0;
    const char *p = s + (sl - xl);
    for (size_t i = 0; i < xl; i++) {
        unsigned char a = (unsigned char)p[i];
        unsigned char b = (unsigned char)suffix[i];
        if (a >= 'A' && a <= 'Z') a = (unsigned char)(a + 32u);
        if (b >= 'A' && b <= 'Z') b = (unsigned char)(b + 32u);
        if (a != b) return 0;
    }
    return 1;
}

static int32_t classify_libarchive_err(struct archive *a, int is_encrypted_entry) {
    const char *msg = a ? archive_error_string(a) : NULL;
    if (msg && (str_contains_ci(msg, "passphrase") ||
                str_contains_ci(msg, "password") ||
                str_contains_ci(msg, "decrypt"))) {
        return BLD_ERR_BAD_PASSWORD;
    }
    if (is_encrypted_entry) {
        return BLD_ERR_BAD_PASSWORD;
    }
    if (msg && (str_contains_ci(msg, "crc") ||
                str_contains_ci(msg, "checksum") ||
                str_contains_ci(msg, "truncated") ||
                str_contains_ci(msg, "corrupt") ||
                str_contains_ci(msg, "bad") ||
                str_contains_ci(msg, "damaged"))) {
        return BLD_ERR_CORRUPT;
    }
    return BLD_ERR_ARCHIVE;
}

static int32_t detect_format_by_path(const char *path) {
    if (!path) return BLD_FMT_AUTO;
    if (ends_with_ci(path, ".tar.gz") || ends_with_ci(path, ".tgz"))     return BLD_FMT_TAR_GZ;
    if (ends_with_ci(path, ".tar.bz2") || ends_with_ci(path, ".tbz2"))   return BLD_FMT_TAR_BZ2;
    if (ends_with_ci(path, ".tar.xz") || ends_with_ci(path, ".txz"))     return BLD_FMT_TAR_XZ;
    if (ends_with_ci(path, ".tar.zst") || ends_with_ci(path, ".tzst"))   return BLD_FMT_TAR_ZST;
    if (ends_with_ci(path, ".tar"))                                       return BLD_FMT_TAR;
    if (ends_with_ci(path, ".zip"))                                       return BLD_FMT_ZIP;
    if (ends_with_ci(path, ".7z"))                                        return BLD_FMT_7Z;
    if (ends_with_ci(path, ".xar"))                                       return BLD_FMT_XAR;
    if (ends_with_ci(path, ".iso"))                                       return BLD_FMT_ISO9660;
    if (ends_with_ci(path, ".rar"))                                       return BLD_FMT_RAR;
    if (ends_with_ci(path, ".aar"))                                       return BLD_FMT_AAR;
    if (ends_with_ci(path, ".aea"))                                       return BLD_FMT_AEA;
    if (ends_with_ci(path, ".dmg"))                                       return BLD_FMT_DMG;
    if (ends_with_ci(path, ".gz"))                                        return BLD_FMT_GZ;
    if (ends_with_ci(path, ".bz2"))                                       return BLD_FMT_BZ2;
    if (ends_with_ci(path, ".xz"))                                        return BLD_FMT_XZ;
    if (ends_with_ci(path, ".lzip") || ends_with_ci(path, ".lz"))        return BLD_FMT_LZIP;
    if (ends_with_ci(path, ".lzma"))                                      return BLD_FMT_LZMA;
    if (ends_with_ci(path, ".lz4"))                                       return BLD_FMT_LZ4;
    if (ends_with_ci(path, ".br"))                                        return BLD_FMT_BR;
    if (ends_with_ci(path, ".lzfse"))                                     return BLD_FMT_LZFSE;
    if (ends_with_ci(path, ".zst"))                                       return BLD_FMT_ZST;
    return BLD_FMT_AUTO;
}

static int clamp_level(int32_t slider_level, int min_v, int max_v) {
    static const int k_map[6] = { 0, 1, 3, 6, 8, 9 };
    int idx = slider_level;
    if (idx < 0) idx = 0;
    if (idx > 5) idx = 5;
    int v = k_map[idx];
    if (v < min_v) v = min_v;
    if (v > max_v) v = max_v;
    return v;
}

static int is_raw_single_stream_format(int32_t fmt) {
    switch (fmt) {
        case BLD_FMT_GZ:
        case BLD_FMT_BZ2:
        case BLD_FMT_XZ:
        case BLD_FMT_LZ4:
        case BLD_FMT_BR:
        case BLD_FMT_LZFSE:
        case BLD_FMT_LZMA:
        case BLD_FMT_LZIP:
        case BLD_FMT_ZST:
            return 1;
        default:
            return 0;
    }
}

static const char *path_basename(const char *p) {
    if (!p) return "";
    const char *slash = strrchr(p, '/');
    return slash ? (slash + 1) : p;
}

static int path_is_selected(const char *entry_path, const char *const *targets, size_t count) {
    if (!targets || count == 0) {
        return 1;
    }
    for (size_t i = 0; i < count; i++) {
        const char *t = targets[i];
        if (!t || !t[0]) continue;
        size_t tlen = strlen(t);
        if (strcmp(entry_path, t) == 0) {
            return 1;
        }
        /* Match directory prefix selections (e.g. target "sub" matches "sub/file.txt"). */
        if (strncmp(entry_path, t, tlen) == 0 && entry_path[tlen] == '/') {
            return 1;
        }
        if (tlen > 1u && t[tlen - 1u] == '/' && strncmp(entry_path, t, tlen) == 0) {
            return 1;
        }
    }
    return 0;
}

static uint64_t calc_input_total_bytes(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return 0;
    if (S_ISREG(st.st_mode)) {
        return (st.st_size > 0) ? (uint64_t)st.st_size : 0;
    }
    if (!S_ISDIR(st.st_mode)) return 0;
    DIR *d = opendir(path);
    if (!d) return 0;
    uint64_t sum = 0;
    struct dirent *de;
    char child[PATH_MAX];
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        int n = snprintf(child, sizeof(child), "%s/%s", path, de->d_name);
        if (n > 0 && (size_t)n < sizeof(child)) {
            sum += calc_input_total_bytes(child);
        }
    }
    closedir(d);
    return sum;
}

static int file_has_magic(const char *path, const uint8_t *magic, size_t mlen) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return 0;
    uint8_t head[16];
    if (mlen > sizeof(head)) { close(fd); return 0; }
    ssize_t r = read(fd, head, mlen);
    close(fd);
    return (r == (ssize_t)mlen && memcmp(head, magic, mlen) == 0) ? 1 : 0;
}

const char *bld_libarchive_version(void) {
    return archive_version_string();
}

/* ============================================================================
 * Safe Destination Creation Helpers (No Symlink Escape, O_NOFOLLOW)
 * ========================================================================== */

static int ensure_dir_no_symlink(const char *dest_real, const char *rel_dir, mode_t mode) {
    char cur[PATH_MAX];
    size_t dlen = strlen(dest_real);
    if (dlen >= sizeof(cur) - 2u) {
        return BLD_ERR_INVALID_ARG;
    }
    memcpy(cur, dest_real, dlen);
    cur[dlen] = '\0';
    size_t cur_len = dlen;

    if (!rel_dir || !rel_dir[0]) {
        return BLD_OK;
    }
    const char *p = rel_dir;
    while (*p) {
        while (*p == '/') p++;
        if (!*p) break;
        const char *slash = strchr(p, '/');
        size_t slen = slash ? (size_t)(slash - p) : strlen(p);
        if (slen == 1u && p[0] == '.') {
            p += slen;
            continue;
        }
        if (slen == 2u && p[0] == '.' && p[1] == '.') {
            return BLD_ERR_ZIP_SLIP;
        }
        if (cur_len + 1u + slen >= sizeof(cur)) {
            return BLD_ERR_INVALID_ARG;
        }
        if (cur_len > 1u || cur[0] != '/') {
            cur[cur_len++] = '/';
        }
        memcpy(cur + cur_len, p, slen);
        cur_len += slen;
        cur[cur_len] = '\0';

        struct stat st;
        if (lstat(cur, &st) == 0) {
            if (S_ISLNK(st.st_mode)) {
                return BLD_ERR_ZIP_SLIP;
            }
            if (!S_ISDIR(st.st_mode)) {
                return BLD_ERR_IO;
            }
        } else if (errno == ENOENT) {
            if (mkdir(cur, mode ? mode : 0755) != 0 && errno != EEXIST) {
                return BLD_ERR_IO;
            }
            if (lstat(cur, &st) != 0 || S_ISLNK(st.st_mode) || !S_ISDIR(st.st_mode)) {
                return BLD_ERR_ZIP_SLIP;
            }
        } else {
            return BLD_ERR_IO;
        }
        p += slen;
    }
    return BLD_OK;
}

static int ensure_parent_dirs(const char *dest_real, const char *rel_path) {
    const char *slash = strrchr(rel_path, '/');
    if (!slash) return BLD_OK;
    size_t plen = (size_t)(slash - rel_path);
    if (plen == 0) return BLD_ERR_ZIP_SLIP;
    char parent[PATH_MAX];
    if (plen >= sizeof(parent)) return BLD_ERR_INVALID_ARG;
    memcpy(parent, rel_path, plen);
    parent[plen] = '\0';
    return ensure_dir_no_symlink(dest_real, parent, 0755);
}

static int strip_leading_dotslash(const char *in, char *out, size_t out_cap) {
    if (!in || !out || out_cap < 2u) return 0;
    const char *p = in;
    while (p[0] == '.' && p[1] == '/') {
        p += 2;
    }
    size_t len = strlen(p);
    if (len == 0 || len >= out_cap) return 0;
    memcpy(out, p, len + 1u);
    return 1;
}

/* ============================================================================
 * Recursive Writer into libarchive
 * ========================================================================== */

typedef struct write_ctx {
    struct archive    *a;
    uint8_t           *buf;
    int32_t            strip_mac;
    uint64_t           total_bytes;
    uint64_t           done_bytes;
    bld_progress_fn    progress_cb;
    void              *progress_ctx;
    bld_archive_stats *stats;
} write_ctx;

static int32_t write_tree_to_archive(write_ctx *ctx, const char *fs_path, const char *arc_path) {
    if (ctx->strip_mac && bld_is_mac_metadata_path(arc_path)) {
        if (ctx->stats) ctx->stats->skipped_mac_meta++;
        return BLD_OK;
    }
    if (ctx->progress_cb && ctx->progress_cb(ctx->progress_ctx, ctx->done_bytes, ctx->total_bytes, arc_path) != 0) {
        return BLD_ERR_CANCELLED;
    }

    struct stat st;
    if (lstat(fs_path, &st) != 0) {
        bld_diag_set_error("archive_create", BLD_ERR_NOT_FOUND, fs_path);
        return BLD_ERR_NOT_FOUND;
    }

    struct archive_entry *entry = archive_entry_new();
    if (!entry) return BLD_ERR_NOMEM;

    archive_entry_copy_stat(entry, &st);
    archive_entry_set_pathname(entry, arc_path);
    archive_entry_xattr_clear(entry);

    if (S_ISLNK(st.st_mode)) {
        char link_buf[PATH_MAX];
        ssize_t ll = readlink(fs_path, link_buf, sizeof(link_buf) - 1u);
        if (ll < 0) {
            archive_entry_free(entry);
            bld_diag_set_error("readlink", BLD_ERR_IO, strerror(errno));
            return BLD_ERR_IO;
        }
        link_buf[ll] = '\0';
        archive_entry_set_symlink(entry, link_buf);
        archive_entry_set_size(entry, 0);
        int wrc = archive_write_header(ctx->a, entry);
        archive_entry_free(entry);
        if (wrc < ARCHIVE_OK) {
            bld_diag_set_error("write_header", BLD_ERR_ARCHIVE, archive_error_string(ctx->a));
            return BLD_ERR_ARCHIVE;
        }
        (void)archive_write_finish_entry(ctx->a);
        if (ctx->stats) { ctx->stats->entry_count++; ctx->stats->symlink_count++; }
        return BLD_OK;
    }

    if (S_ISDIR(st.st_mode)) {
        archive_entry_set_size(entry, 0);
        int wrc = archive_write_header(ctx->a, entry);
        archive_entry_free(entry);
        if (wrc < ARCHIVE_OK) {
            bld_diag_set_error("write_header", BLD_ERR_ARCHIVE, archive_error_string(ctx->a));
            return BLD_ERR_ARCHIVE;
        }
        (void)archive_write_finish_entry(ctx->a);
        if (ctx->stats) { ctx->stats->entry_count++; ctx->stats->dir_count++; }

        DIR *d = opendir(fs_path);
        if (!d) {
            bld_diag_set_error("opendir", BLD_ERR_IO, strerror(errno));
            return BLD_ERR_IO;
        }
        int32_t rc = BLD_OK;
        struct dirent *de;
        char child_fs[PATH_MAX];
        char child_arc[PATH_MAX];
        while ((de = readdir(d)) != NULL && rc == BLD_OK) {
            if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
            int n1 = snprintf(child_fs, sizeof(child_fs), "%s/%s", fs_path, de->d_name);
            int n2 = snprintf(child_arc, sizeof(child_arc), "%s/%s", arc_path, de->d_name);
            if (n1 <= 0 || (size_t)n1 >= sizeof(child_fs) || n2 <= 0 || (size_t)n2 >= sizeof(child_arc)) {
                rc = BLD_ERR_INVALID_ARG;
                break;
            }
            rc = write_tree_to_archive(ctx, child_fs, child_arc);
        }
        closedir(d);
        return rc;
    }

    if (S_ISREG(st.st_mode)) {
        int fd = open(fs_path, O_RDONLY | O_NOFOLLOW);
        if (fd < 0) {
            archive_entry_free(entry);
            bld_diag_set_error("open", BLD_ERR_IO, strerror(errno));
            return BLD_ERR_IO;
        }
        int wrc = archive_write_header(ctx->a, entry);
        archive_entry_free(entry);
        if (wrc < ARCHIVE_OK) {
            close(fd);
            bld_diag_set_error("write_header", BLD_ERR_ARCHIVE, archive_error_string(ctx->a));
            return BLD_ERR_ARCHIVE;
        }
        int32_t rc = BLD_OK;
        for (;;) {
            if (ctx->progress_cb && ctx->progress_cb(ctx->progress_ctx, ctx->done_bytes, ctx->total_bytes, arc_path) != 0) {
                rc = BLD_ERR_CANCELLED;
                break;
            }
            ssize_t r = read(fd, ctx->buf, BLD_STREAM_BUF_SIZE);
            if (r < 0) {
                if (errno == EINTR) continue;
                bld_diag_set_error("read", BLD_ERR_IO, strerror(errno));
                rc = BLD_ERR_IO;
                break;
            }
            if (r == 0) break;
            size_t off = 0;
            while (off < (size_t)r) {
                ssize_t w = archive_write_data(ctx->a, ctx->buf + off, (size_t)r - off);
                if (w < 0) {
                    bld_diag_set_error("write_data", BLD_ERR_ARCHIVE, archive_error_string(ctx->a));
                    rc = BLD_ERR_ARCHIVE;
                    break;
                }
                off += (size_t)w;
                ctx->done_bytes += (uint64_t)w;
                if (ctx->stats) {
                    ctx->stats->total_bytes += (uint64_t)w;
                    ctx->stats->checksum_fnv32 = fnv1a_update(ctx->stats->checksum_fnv32, ctx->buf + off - (size_t)w, (size_t)w);
                }
            }
            if (rc != BLD_OK) break;
        }
        close(fd);
        (void)archive_write_finish_entry(ctx->a);
        if (ctx->stats) { ctx->stats->entry_count++; ctx->stats->file_count++; }
        return rc;
    }

    archive_entry_free(entry);
    return BLD_OK;
}

/* ============================================================================
 * Raw Stream Engine (libarchive raw for gz/bz2/xz/lzip + libcompression for lz4/br/lzfse/lzma)
 * ========================================================================== */

#if BLD_HAVE_LIBCOMPRESSION
static int32_t libcompression_algo_for_fmt(int32_t fmt, compression_algorithm *algo_out) {
    switch (fmt) {
        case BLD_FMT_LZ4:   *algo_out = COMPRESSION_LZ4;    return BLD_OK;
        case BLD_FMT_BR:    *algo_out = COMPRESSION_BROTLI; return BLD_OK;
        case BLD_FMT_LZFSE: *algo_out = COMPRESSION_LZFSE;  return BLD_OK;
        case BLD_FMT_LZMA:  *algo_out = COMPRESSION_LZMA;   return BLD_OK;
        default:            return BLD_ERR_UNSUPPORTED;
    }
}

static int32_t libcompression_stream_file(
    const char            *src_path,
    const char            *dst_path,
    compression_algorithm  algo,
    int                    is_encode,
    bld_progress_fn        progress_cb,
    void                  *progress_ctx,
    uint64_t              *bytes_out
) {
    if (bytes_out) *bytes_out = 0;
    struct stat st;
    if (lstat(src_path, &st) != 0 || !S_ISREG(st.st_mode)) {
        bld_diag_set_error("libcompression", BLD_ERR_IO, "source is not a regular file");
        return BLD_ERR_IO;
    }
    uint64_t total = (st.st_size > 0) ? (uint64_t)st.st_size : 0;

    int in_fd = open(src_path, O_RDONLY | O_NOFOLLOW);
    if (in_fd < 0) return BLD_ERR_IO;

    int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (out_fd < 0) {
        close(in_fd);
        return BLD_ERR_IO;
    }

    uint8_t *in_buf  = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    uint8_t *out_buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!in_buf || !out_buf) {
        free(in_buf);
        free(out_buf);
        close(in_fd);
        close(out_fd);
        (void)unlink(dst_path);
        return BLD_ERR_NOMEM;
    }

    compression_stream stream;
    memset(&stream, 0, sizeof(stream));
    compression_status cstat = compression_stream_init(
        &stream,
        is_encode ? COMPRESSION_STREAM_ENCODE : COMPRESSION_STREAM_DECODE,
        algo
    );
    if (cstat != COMPRESSION_STATUS_OK) {
        free(in_buf);
        free(out_buf);
        close(in_fd);
        close(out_fd);
        (void)unlink(dst_path);
        bld_diag_set_error("libcompression", BLD_ERR_ARCHIVE, "compression_stream_init failed");
        return BLD_ERR_ARCHIVE;
    }

    uint64_t read_total = 0;
    uint64_t wrote_total = 0;
    int eof = 0;
    int32_t rc = BLD_OK;

    stream.src_ptr = in_buf;
    stream.src_size = 0;
    stream.dst_ptr = out_buf;
    stream.dst_size = BLD_STREAM_BUF_SIZE;

    for (;;) {
        if (stream.src_size == 0 && !eof) {
            if (progress_cb && progress_cb(progress_ctx, read_total, total, src_path) != 0) {
                rc = BLD_ERR_CANCELLED;
                break;
            }
            ssize_t r = read(in_fd, in_buf, BLD_STREAM_BUF_SIZE);
            if (r < 0) {
                if (errno == EINTR) continue;
                rc = BLD_ERR_IO;
                break;
            }
            if (r == 0) {
                eof = 1;
            } else {
                stream.src_ptr = in_buf;
                stream.src_size = (size_t)r;
                read_total += (uint64_t)r;
            }
        }

        cstat = compression_stream_process(&stream, eof ? COMPRESSION_STREAM_FINALIZE : 0);
        if (cstat == COMPRESSION_STATUS_ERROR) {
            bld_diag_set_error("libcompression", BLD_ERR_CORRUPT, "stream process error");
            rc = BLD_ERR_CORRUPT;
            break;
        }

        size_t produced = BLD_STREAM_BUF_SIZE - stream.dst_size;
        if (produced > 0) {
            size_t off = 0;
            while (off < produced) {
                ssize_t w = write(out_fd, out_buf + off, produced - off);
                if (w < 0) {
                    if (errno == EINTR) continue;
                    rc = BLD_ERR_IO;
                    break;
                }
                off += (size_t)w;
                wrote_total += (uint64_t)w;
            }
            if (rc != BLD_OK) break;
            stream.dst_ptr = out_buf;
            stream.dst_size = BLD_STREAM_BUF_SIZE;
        }

        if (cstat == COMPRESSION_STATUS_END) {
            break;
        }
    }

    (void)compression_stream_destroy(&stream);
    if (rc == BLD_OK && fsync(out_fd) != 0) rc = BLD_ERR_IO;
    close(out_fd);
    close(in_fd);
    free(in_buf);
    free(out_buf);

    if (rc != BLD_OK) {
        (void)unlink(dst_path);
        return rc;
    }
    if (bytes_out) *bytes_out = wrote_total;
    if (progress_cb) (void)progress_cb(progress_ctx, total, total, dst_path);
    return BLD_OK;
}
#endif /* BLD_HAVE_LIBCOMPRESSION */

static int32_t libarchive_raw_compress_file(
    const char      *src_path,
    const char      *dst_path,
    int32_t          format,
    int32_t          level,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
) {
    if (bytes_out) *bytes_out = 0;
    struct stat st;
    if (lstat(src_path, &st) != 0 || !S_ISREG(st.st_mode)) {
        return BLD_ERR_IO;
    }
    uint64_t total = (st.st_size > 0) ? (uint64_t)st.st_size : 0;

    struct archive *a = archive_write_new();
    if (!a) return BLD_ERR_NOMEM;

    int frc = archive_write_set_format_raw(a);
    if (frc != ARCHIVE_OK) {
        archive_write_free(a);
        return BLD_ERR_UNSUPPORTED;
    }
    (void)archive_write_set_bytes_in_last_block(a, 1);

    char lvl_str[8];
    switch (format) {
        case BLD_FMT_GZ:
            frc = archive_write_add_filter_gzip(a);
            snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(level, 1, 9));
            if (frc == ARCHIVE_OK) (void)archive_write_set_filter_option(a, "gzip", "compression-level", lvl_str);
            break;
        case BLD_FMT_BZ2:
            frc = archive_write_add_filter_bzip2(a);
            snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(level, 1, 9));
            if (frc == ARCHIVE_OK) (void)archive_write_set_filter_option(a, "bzip2", "compression-level", lvl_str);
            break;
        case BLD_FMT_XZ:
            frc = archive_write_add_filter_xz(a);
            snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(level, 0, 9));
            if (frc == ARCHIVE_OK) (void)archive_write_set_filter_option(a, "xz", "compression-level", lvl_str);
            break;
        case BLD_FMT_LZIP:
            frc = archive_write_add_filter_lzip(a);
            snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(level, 0, 9));
            if (frc == ARCHIVE_OK) (void)archive_write_set_filter_option(a, "lzip", "compression-level", lvl_str);
            break;
        default:
            archive_write_free(a);
            return BLD_ERR_UNSUPPORTED;
    }
    if (frc != ARCHIVE_OK) {
        bld_diag_set_error("raw_compress", BLD_ERR_ARCHIVE, archive_error_string(a));
        archive_write_free(a);
        return BLD_ERR_ARCHIVE;
    }

    if (archive_write_open_filename(a, dst_path) != ARCHIVE_OK) {
        bld_diag_set_error("raw_compress", BLD_ERR_IO, archive_error_string(a));
        archive_write_free(a);
        return BLD_ERR_IO;
    }

    int in_fd = open(src_path, O_RDONLY | O_NOFOLLOW);
    if (in_fd < 0) {
        archive_write_close(a);
        archive_write_free(a);
        (void)unlink(dst_path);
        return BLD_ERR_IO;
    }

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    struct archive_entry *entry = archive_entry_new();
    if (!buf || !entry) {
        free(buf);
        if (entry) archive_entry_free(entry);
        close(in_fd);
        archive_write_close(a);
        archive_write_free(a);
        (void)unlink(dst_path);
        return BLD_ERR_NOMEM;
    }

    archive_entry_set_pathname(entry, path_basename(src_path));
    archive_entry_set_filetype(entry, S_IFREG);
    archive_entry_set_perm(entry, 0644);
    archive_entry_set_size(entry, st.st_size);

    int32_t rc = BLD_OK;
    if (archive_write_header(a, entry) < ARCHIVE_OK) {
        rc = BLD_ERR_ARCHIVE;
    }
    archive_entry_free(entry);

    uint64_t done = 0;
    while (rc == BLD_OK) {
        if (progress_cb && progress_cb(progress_ctx, done, total, src_path) != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }
        ssize_t r = read(in_fd, buf, BLD_STREAM_BUF_SIZE);
        if (r < 0) {
            if (errno == EINTR) continue;
            rc = BLD_ERR_IO;
            break;
        }
        if (r == 0) break;
        ssize_t w = archive_write_data(a, buf, (size_t)r);
        if (w < 0) {
            rc = BLD_ERR_ARCHIVE;
            break;
        }
        done += (uint64_t)r;
    }

    free(buf);
    close(in_fd);
    if (archive_write_close(a) != ARCHIVE_OK && rc == BLD_OK) {
        rc = BLD_ERR_ARCHIVE;
    }
    archive_write_free(a);

    if (rc != BLD_OK) {
        (void)unlink(dst_path);
        return rc;
    }
    struct stat ost;
    if (bytes_out && lstat(dst_path, &ost) == 0 && ost.st_size >= 0) {
        *bytes_out = (uint64_t)ost.st_size;
    }
    return BLD_OK;
}

static int32_t libarchive_raw_decompress_file(
    const char      *src_path,
    const char      *dst_path,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
) {
    if (bytes_out) *bytes_out = 0;
    struct stat st;
    if (lstat(src_path, &st) != 0 || !S_ISREG(st.st_mode)) {
        bld_diag_set_error("raw_decompress", BLD_ERR_IO, "source is not a regular file");
        return BLD_ERR_IO;
    }
    if (st.st_size <= 0) {
        bld_diag_set_error("raw_decompress", BLD_ERR_CORRUPT, "empty compressed input file");
        return BLD_ERR_CORRUPT;
    }
    uint64_t total = (uint64_t)st.st_size;

    struct archive *a = archive_read_new();
    if (!a) return BLD_ERR_NOMEM;
    (void)archive_read_support_filter_gzip(a);
    (void)archive_read_support_filter_bzip2(a);
    (void)archive_read_support_filter_xz(a);
    (void)archive_read_support_filter_lzma(a);
    (void)archive_read_support_filter_lzip(a);
    (void)archive_read_support_format_raw(a);
    /* Support valid empty .gz/.bz2/.xz/.lzip streams (0 uncompressed bytes). */
    (void)archive_read_support_format_empty(a);

    if (archive_read_open_filename(a, src_path, BLD_STREAM_BUF_SIZE) != ARCHIVE_OK) {
        bld_diag_set_error("raw_decompress", BLD_ERR_ARCHIVE, archive_error_string(a));
        archive_read_free(a);
        return BLD_ERR_ARCHIVE;
    }

    struct archive_entry *entry = NULL;
    int rrc = archive_read_next_header(a, &entry);
    if (rrc == ARCHIVE_EOF) {
        /* Valid empty compressed stream (e.g. 20-byte empty gzip): write 0-byte output. */
        int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
        if (out_fd < 0) {
            (void)archive_read_close(a);
            archive_read_free(a);
            return BLD_ERR_IO;
        }
        int32_t erc = (fsync(out_fd) == 0) ? BLD_OK : BLD_ERR_IO;
        close(out_fd);
        (void)archive_read_close(a);
        archive_read_free(a);
        if (erc == BLD_OK && progress_cb) (void)progress_cb(progress_ctx, total, total, dst_path);
        return erc;
    }
    if (rrc != ARCHIVE_OK) {
        bld_diag_set_error("raw_decompress", BLD_ERR_CORRUPT, archive_error_string(a));
        archive_read_free(a);
        return BLD_ERR_CORRUPT;
    }

    int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (out_fd < 0) {
        archive_read_free(a);
        return BLD_ERR_IO;
    }
    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        close(out_fd);
        (void)unlink(dst_path);
        archive_read_free(a);
        return BLD_ERR_NOMEM;
    }

    uint64_t wrote = 0;
    int32_t rc = BLD_OK;
    for (;;) {
        if (progress_cb && progress_cb(progress_ctx, (uint64_t)archive_filter_bytes(a, -1), total, src_path) != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }
        ssize_t n = archive_read_data(a, buf, BLD_STREAM_BUF_SIZE);
        if (n < 0) {
            bld_diag_set_error("raw_decompress", BLD_ERR_CORRUPT, archive_error_string(a));
            rc = BLD_ERR_CORRUPT;
            break;
        }
        if (n == 0) break;
        size_t off = 0;
        while (off < (size_t)n) {
            ssize_t w = write(out_fd, buf + off, (size_t)n - off);
            if (w < 0) {
                if (errno == EINTR) continue;
                rc = BLD_ERR_IO;
                break;
            }
            off += (size_t)w;
            wrote += (uint64_t)w;
        }
        if (rc != BLD_OK) break;
    }

    free(buf);
    if (rc == BLD_OK && fsync(out_fd) != 0) rc = BLD_ERR_IO;
    close(out_fd);
    (void)archive_read_close(a);
    archive_read_free(a);

    if (rc != BLD_OK) {
        (void)unlink(dst_path);
        return rc;
    }
    if (bytes_out) *bytes_out = wrote;
    return BLD_OK;
}

static int32_t delegate_cli_stream(
    int32_t     tool_id,
    const char *src_path,
    const char *dst_path,
    int         is_compress,
    int32_t     level
) {
    char tool_path[BLD_TOOL_PATH_MAX];
    if (bld_tool_find_path(tool_id, tool_path, sizeof(tool_path)) != BLD_OK) {
        bld_diag_set_error("stream", BLD_ERR_MISSING_TOOL, "required external codec tool not installed");
        return BLD_ERR_MISSING_TOOL;
    }

    char lvl_arg[16];
    const char *argv[8];
    size_t argc = 0;
    argv[argc++] = tool_path;
    if (is_compress) {
        if (tool_id == BLD_TOOL_ZSTD) {
            int zlvl = clamp_level(level, 1, 19);
            if (level >= 5) zlvl = 19;
            snprintf(lvl_arg, sizeof(lvl_arg), "-%d", zlvl);
            argv[argc++] = lvl_arg;
            argv[argc++] = "-f";
            argv[argc++] = "-o";
            argv[argc++] = dst_path;
            argv[argc++] = src_path;
        } else if (tool_id == BLD_TOOL_BROTLI) {
            int blvl = (level <= 0) ? 0 : (level * 2 + 1);
            if (blvl > 11) blvl = 11;
            snprintf(lvl_arg, sizeof(lvl_arg), "-q%d", blvl);
            argv[argc++] = lvl_arg;
            argv[argc++] = "-f";
            argv[argc++] = "-o";
            argv[argc++] = dst_path;
            argv[argc++] = src_path;
        } else if (tool_id == BLD_TOOL_LZ4) {
            int llvl = clamp_level(level, 1, 12);
            snprintf(lvl_arg, sizeof(lvl_arg), "-%d", llvl);
            argv[argc++] = lvl_arg;
            argv[argc++] = "-f";
            argv[argc++] = src_path;
            argv[argc++] = dst_path;
        } else {
            return BLD_ERR_UNSUPPORTED;
        }
    } else {
        argv[argc++] = "-d";
        argv[argc++] = "-f";
        if (tool_id == BLD_TOOL_LZ4) {
            argv[argc++] = src_path;
            argv[argc++] = dst_path;
        } else {
            argv[argc++] = "-o";
            argv[argc++] = dst_path;
            argv[argc++] = src_path;
        }
    }

    char ebuf[512];
    bld_exec_result eres;
    int32_t rc = bld_exec_argv(argv, argc, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
    if (rc != BLD_OK) {
        bld_diag_set_error("stream_cli", rc, ebuf);
    }
    return rc;
}

int32_t bld_stream_compress(
    const char      *src_path,
    const char      *dst_path,
    int32_t          format,
    int32_t          level,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
) {
    if (!src_path || !dst_path || !src_path[0] || !dst_path[0]) {
        return BLD_ERR_INVALID_ARG;
    }
    if (format == BLD_FMT_AUTO) {
        format = detect_format_by_path(dst_path);
    }
    if (format == BLD_FMT_GZ || format == BLD_FMT_BZ2 || format == BLD_FMT_XZ || format == BLD_FMT_LZIP) {
        return libarchive_raw_compress_file(src_path, dst_path, format, level, progress_cb, progress_ctx, bytes_out);
    }
    if (format == BLD_FMT_ZST) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_ZSTD, src_path, dst_path, 1, level);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
#if BLD_HAVE_LIBCOMPRESSION
    compression_algorithm algo;
    if (libcompression_algo_for_fmt(format, &algo) == BLD_OK) {
        return libcompression_stream_file(src_path, dst_path, algo, 1, progress_cb, progress_ctx, bytes_out);
    }
#endif
    /* Linux: delegate lz4/br/lzma to external CLIs when available. */
    if (format == BLD_FMT_LZ4) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_LZ4, src_path, dst_path, 1, level);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
    if (format == BLD_FMT_BR) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_BROTLI, src_path, dst_path, 1, level);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
    return BLD_ERR_UNSUPPORTED;
}

int32_t bld_stream_decompress(
    const char      *src_path,
    const char      *dst_path,
    int32_t          format,
    bld_progress_fn  progress_cb,
    void            *progress_ctx,
    uint64_t        *bytes_out
) {
    if (!src_path || !dst_path || !src_path[0] || !dst_path[0]) {
        return BLD_ERR_INVALID_ARG;
    }
    if (format == BLD_FMT_AUTO) {
        format = detect_format_by_path(src_path);
    }
    if (format == BLD_FMT_GZ || format == BLD_FMT_BZ2 || format == BLD_FMT_XZ || format == BLD_FMT_LZIP) {
        return libarchive_raw_decompress_file(src_path, dst_path, progress_cb, progress_ctx, bytes_out);
    }
    if (format == BLD_FMT_ZST) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_ZSTD, src_path, dst_path, 0, 0);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
    /* Standard LZ4 frame magic (04 22 4D 18) delegates to lz4 CLI if present. */
    if (format == BLD_FMT_LZ4) {
        static const uint8_t lz4_magic[4] = { 0x04, 0x22, 0x4D, 0x18 };
        if (file_has_magic(src_path, lz4_magic, 4u)) {
            int32_t rc = delegate_cli_stream(BLD_TOOL_LZ4, src_path, dst_path, 0, 0);
            struct stat ost;
            if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
            return rc;
        }
    }
#if BLD_HAVE_LIBCOMPRESSION
    compression_algorithm algo;
    if (libcompression_algo_for_fmt(format, &algo) == BLD_OK) {
        return libcompression_stream_file(src_path, dst_path, algo, 0, progress_cb, progress_ctx, bytes_out);
    }
#endif
    /* Linux: delegate lz4/br/lzma to external CLIs when available. */
    if (format == BLD_FMT_LZ4) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_LZ4, src_path, dst_path, 0, 0);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
    if (format == BLD_FMT_BR) {
        int32_t rc = delegate_cli_stream(BLD_TOOL_BROTLI, src_path, dst_path, 0, 0);
        struct stat ost;
        if (rc == BLD_OK && bytes_out && lstat(dst_path, &ost) == 0) *bytes_out = (uint64_t)ost.st_size;
        return rc;
    }
    return BLD_ERR_UNSUPPORTED;
}

/* ============================================================================
 * Delegated Archive Backends: aa / aea / diskutil-dmg / 7zz / unrar / tar.zst
 * ========================================================================== */

#if !BLD_HAVE_MAC_BACKENDS
/* Linux/Windows stubs: macOS-only archive containers are unsupported. */
static int32_t create_aar_via_cli(
    const char *archive_path, const char *const *input_paths,
    size_t input_count, const bld_create_opts *opts)
{
    (void)archive_path; (void)input_paths; (void)input_count; (void)opts;
    bld_diag_set_error("aar", BLD_ERR_UNSUPPORTED, "AppleArchive (.aar/.aea) is macOS-only");
    return BLD_ERR_UNSUPPORTED;
}
static int32_t create_aea_via_cli(
    const char *archive_path, const char *const *input_paths,
    size_t input_count, const bld_create_opts *opts)
{
    (void)archive_path; (void)input_paths; (void)input_count; (void)opts;
    bld_diag_set_error("aea", BLD_ERR_UNSUPPORTED, "AppleEncryptedArchive (.aea) is macOS-only");
    return BLD_ERR_UNSUPPORTED;
}
static int32_t create_dmg_via_cli(
    const char *archive_path, const char *const *input_paths,
    size_t input_count, const bld_create_opts *opts)
{
    (void)archive_path; (void)input_paths; (void)input_count; (void)opts;
    bld_diag_set_error("dmg", BLD_ERR_UNSUPPORTED, "DMG creation is macOS-only");
    return BLD_ERR_UNSUPPORTED;
}
#else
static int32_t create_aar_via_cli(
    const char            *archive_path,
    const char            *const *input_paths,
    size_t                 input_count,
    const bld_create_opts *opts
) {
    if (input_count != 1u) {
        bld_diag_set_error("aa", BLD_ERR_UNSUPPORTED, "aa archive expects a single directory/file root");
        return BLD_ERR_UNSUPPORTED;
    }
    int has_pw = (opts->password && opts->password[0]);
    if (has_pw && strlen(opts->password) < BLD_AEA_MIN_PW_LEN) {
        bld_diag_set_error("aa", BLD_ERR_PASSWORD_SHORT, "AppleArchive/AEA scrypt requires password > 16 characters");
        return BLD_ERR_PASSWORD_SHORT;
    }

    char pw_file[64];
    pw_file[0] = '\0';
    if (has_pw) {
        int32_t prc = bld_secret_tmpfile_create(opts->password, pw_file, sizeof(pw_file));
        if (prc != BLD_OK) return prc;
    }

    const char *algo = "lzfse";
    if (opts->level <= 0) algo = "raw";
    else if (opts->level == 1) algo = "lz4";
    else if (opts->level == 2) algo = "zlib";
    else if (opts->level >= 4) algo = "lzma";

    struct stat st;
    int is_dir = (lstat(input_paths[0], &st) == 0 && S_ISDIR(st.st_mode)) ? 1 : 0;

    const char *argv[24];
    size_t argc = 0;
    argv[argc++] = "/usr/bin/aa";
    argv[argc++] = "archive";
    argv[argc++] = is_dir ? "-D" : "-i";
    argv[argc++] = input_paths[0];
    argv[argc++] = "-o";
    argv[argc++] = archive_path;
    argv[argc++] = "-a";
    argv[argc++] = algo;
    if (opts->strip_mac_metadata && is_dir) {
        argv[argc++] = "-exclude-field";
        argv[argc++] = "xat,acl";
        argv[argc++] = "-exclude-name";
        argv[argc++] = ".DS_Store";
        argv[argc++] = "-exclude-name";
        argv[argc++] = "__MACOSX";
        argv[argc++] = "-exclude-regex";
        argv[argc++] = "(^|/)\\._";
    }
    if (has_pw) {
        argv[argc++] = "-password";
        argv[argc++] = pw_file;
    }

    char ebuf[512];
    bld_exec_result eres;
    int32_t rc = bld_exec_argv(argv, argc, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
    if (pw_file[0]) bld_secret_tmpfile_destroy(pw_file);
    if (rc != BLD_OK) {
        bld_diag_set_error("aa", rc, ebuf);
    }
    return rc;
}

static int32_t create_aea_via_cli(
    const char            *archive_path,
    const char            *const *input_paths,
    size_t                 input_count,
    const bld_create_opts *opts
) {
    if (input_count != 1u) {
        bld_diag_set_error("aea", BLD_ERR_UNSUPPORTED, "aea expects a single input file");
        return BLD_ERR_UNSUPPORTED;
    }
    struct stat st;
    if (lstat(input_paths[0], &st) != 0) {
        bld_diag_set_error("aea", BLD_ERR_NOT_FOUND, input_paths[0]);
        return BLD_ERR_NOT_FOUND;
    }
    if (S_ISDIR(st.st_mode)) {
        bld_diag_set_error("aea", BLD_ERR_UNSUPPORTED,
            "aea encrypts a single file; use -f aar with password for directories");
        return BLD_ERR_UNSUPPORTED;
    }
    if (!opts->password || !opts->password[0]) {
        bld_diag_set_error("aea", BLD_ERR_INVALID_ARG, "aea requires a password (> 16 characters)");
        return BLD_ERR_INVALID_ARG;
    }
    if (strlen(opts->password) < BLD_AEA_MIN_PW_LEN) {
        bld_diag_set_error("aea", BLD_ERR_PASSWORD_SHORT, "AEA profile 5 (scrypt) rejects passwords <= 16 characters");
        return BLD_ERR_PASSWORD_SHORT;
    }

    char pw_file[64];
    int32_t prc = bld_secret_tmpfile_create(opts->password, pw_file, sizeof(pw_file));
    if (prc != BLD_OK) return prc;

    const char *algo = "lzfse";
    if (opts->level <= 0) algo = "none";
    else if (opts->level == 1) algo = "lz4";
    else if (opts->level == 2) algo = "zlib";
    else if (opts->level >= 4) algo = "lzma";

    const char *argv[12] = {
        "/usr/bin/aea", "encrypt",
        "-profile", "5",
        "-a", algo,
        "-password", pw_file,
        "-i", input_paths[0],
        "-o", archive_path
    };
    char ebuf[512];
    bld_exec_result eres;
    int32_t rc = bld_exec_argv(argv, 12u, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
    bld_secret_tmpfile_destroy(pw_file);
    if (rc != BLD_OK) {
        bld_diag_set_error("aea", rc, ebuf);
    }
    return rc;
}

static int32_t create_dmg_via_cli(
    const char            *archive_path,
    const char            *const *input_paths,
    size_t                 input_count,
    const bld_create_opts *opts
) {
    if (input_count != 1u) {
        bld_diag_set_error("dmg", BLD_ERR_UNSUPPORTED, "dmg expects a single folder source");
        return BLD_ERR_UNSUPPORTED;
    }
    int has_pw = (opts->password && opts->password[0]);
    const char *dmg_fmt = "UDZO";
    if (opts->level <= 0) dmg_fmt = "RAW";
    else if (opts->level == 1) dmg_fmt = "ULFO";
    else if (opts->level >= 4) dmg_fmt = "ULMO";

    char pw_stdin[512];
    size_t pw_stdin_len = 0;
    if (has_pw) {
        int n = snprintf(pw_stdin, sizeof(pw_stdin), "%s\n", opts->password);
        if (n <= 0 || (size_t)n >= sizeof(pw_stdin)) return BLD_ERR_INVALID_ARG;
        pw_stdin_len = (size_t)n;
    }

    const char *argv[12];
    size_t argc = 0;
    argv[argc++] = "/usr/sbin/diskutil";
    argv[argc++] = "image";
    argv[argc++] = "create";
    if (has_pw) {
        argv[argc++] = "--encrypt";
        argv[argc++] = "--stdinpassphrase";
    }
    argv[argc++] = "from";
    argv[argc++] = "--format";
    argv[argc++] = dmg_fmt;
    argv[argc++] = input_paths[0];
    argv[argc++] = archive_path;

    char ebuf[512];
    bld_exec_result eres;
    int32_t rc = bld_exec_argv(
        argv, argc,
        has_pw ? (const uint8_t *)pw_stdin : NULL, pw_stdin_len,
        NULL, 0, NULL,
        ebuf, sizeof(ebuf), NULL,
        0, NULL, NULL, &eres
    );
    /* Clear stack password copy immediately. */
    memset(pw_stdin, 0, sizeof(pw_stdin));

    if (rc != BLD_OK) {
        /* Fallback to /usr/bin/hdiutil only if diskutil image failed. */
        const char *hargv[12];
        size_t hargc = 0;
        hargv[hargc++] = "/usr/bin/hdiutil";
        hargv[hargc++] = "create";
        hargv[hargc++] = "-srcfolder";
        hargv[hargc++] = input_paths[0];
        hargv[hargc++] = "-format";
        hargv[hargc++] = dmg_fmt;
        if (has_pw) {
            int n = snprintf(pw_stdin, sizeof(pw_stdin), "%s", opts->password);
            if (n > 0 && (size_t)n < sizeof(pw_stdin)) {
                pw_stdin_len = (size_t)n;
            }
            hargv[hargc++] = "-encryption";
            hargv[hargc++] = "AES-256";
            hargv[hargc++] = "-stdinpass";
        }
        hargv[hargc++] = "-ov";
        hargv[hargc++] = archive_path;
        rc = bld_exec_argv(
            hargv, hargc,
            has_pw ? (const uint8_t *)pw_stdin : NULL, pw_stdin_len,
            NULL, 0, NULL,
            ebuf, sizeof(ebuf), NULL,
            0, NULL, NULL, &eres
        );
        memset(pw_stdin, 0, sizeof(pw_stdin));
        if (rc != BLD_OK) {
            bld_diag_set_error("dmg", rc, ebuf);
        }
    }
    return rc;
}
#endif /* BLD_HAVE_MAC_BACKENDS */

static int32_t create_7z_via_tool(
    const char            *tool_path,
    const char            *archive_path,
    const char            *const *input_paths,
    size_t                 input_count,
    const bld_create_opts *opts
) {
    int has_pw = (opts->password && opts->password[0]);
    int mx = clamp_level(opts->level, 0, 9);
    char mx_arg[16];
    snprintf(mx_arg, sizeof(mx_arg), "-mx=%d", mx);

    /* Never put password in argv — 7zz reads password via stdin when -p (no arg) is omitted? Note: 7zz only reads tty for bare -p; use fail-closed if unsupported cleanly. */
    if (has_pw) {
        bld_diag_set_error("7zz", BLD_ERR_UNSUPPORTED, "refusing to pass 7zz password on argv; pipe mode not enabled");
        return BLD_ERR_UNSUPPORTED;
    }

    size_t cap = input_count + 12u;
    const char **argv = (const char **)calloc(cap, sizeof(char *));
    if (!argv) return BLD_ERR_NOMEM;
    size_t argc = 0;
    argv[argc++] = tool_path;
    argv[argc++] = "a";
    argv[argc++] = "-t7z";
    argv[argc++] = mx_arg;
    argv[argc++] = "-y";
    argv[argc++] = archive_path;
    for (size_t i = 0; i < input_count; i++) {
        argv[argc++] = input_paths[i];
    }

    char ebuf[512];
    bld_exec_result eres;
    int32_t rc = bld_exec_argv(argv, argc, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
    free(argv);
    if (rc != BLD_OK) {
        bld_diag_set_error("7zz", rc, ebuf);
    }
    return rc;
}

/* ============================================================================
 * Public Archive API
 * ========================================================================== */

int32_t bld_archive_create_libarchive(
    const char             *archive_path,
    const char             *const *input_paths,
    size_t                  input_count,
    const bld_create_opts  *opts,
    bld_archive_stats      *stats_out
) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!archive_path || !archive_path[0] || !input_paths || input_count == 0 || !opts) {
        return BLD_ERR_INVALID_ARG;
    }

    int32_t fmt = (opts->format == BLD_FMT_AUTO) ? detect_format_by_path(archive_path) : opts->format;
    int has_pw = (opts->password && opts->password[0]);

    /* CRITICAL INVARIANT #2: NEVER allow libarchive's 7zip writer to accept a password (silently writes enc=0!). */
    if (fmt == BLD_FMT_7Z && (has_pw || opts->encrypt_mode != BLD_ENC_NONE)) {
        bld_diag_set_error("archive_create_libarchive", BLD_ERR_UNSUPPORTED,
            "libarchive 7zip writer silently ignores passwords (enc=0); refusing encrypted 7z via libarchive");
        return BLD_ERR_UNSUPPORTED;
    }

    /* Raw single-stream formats delegate to raw helper. */
    if (is_raw_single_stream_format(fmt)) {
        if (input_count != 1u) {
            bld_diag_set_error("archive_create", BLD_ERR_UNSUPPORTED, "single-stream format accepts one file; use tar.*");
            return BLD_ERR_UNSUPPORTED;
        }
        uint64_t out_bytes = 0;
        int32_t rc = bld_stream_compress(input_paths[0], archive_path, fmt, opts->level, opts->progress_cb, opts->progress_ctx, &out_bytes);
        if (rc == BLD_OK && stats_out) {
            stats_out->entry_count = 1;
            stats_out->file_count = 1;
            stats_out->packed_bytes = out_bytes;
        }
        return rc;
    }

    /* Reject encryption on formats without genuine native encryption in libarchive. */
    if (has_pw && fmt != BLD_FMT_ZIP) {
        bld_diag_set_error("archive_create", BLD_ERR_UNSUPPORTED, "format does not support genuine encryption in libarchive");
        return BLD_ERR_UNSUPPORTED;
    }

    struct archive *a = archive_write_new();
    if (!a) return BLD_ERR_NOMEM;

    int frc = ARCHIVE_FATAL;
    char lvl_str[8];

    switch (fmt) {
        case BLD_FMT_ZIP:
            frc = archive_write_set_format_zip(a);
            if (frc == ARCHIVE_OK) {
                if (opts->level <= 0) {
                    frc = archive_write_set_format_option(a, "zip", "compression", "store");
                } else {
                    snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(opts->level, 1, 9));
                    frc = archive_write_set_format_option(a, "zip", "compression-level", lvl_str);
                }
            }
            /* CRITICAL INVARIANT #1: Real WinZip AE-2 AES-256 ONLY (never traditional ZipCrypto!). */
            if (frc == ARCHIVE_OK && (has_pw || opts->encrypt_mode == BLD_ENC_AES256_ZIP)) {
                if (!has_pw) {
                    archive_write_free(a);
                    bld_diag_set_error("archive_create", BLD_ERR_INVALID_ARG, "AES-256 ZIP requires non-empty password");
                    return BLD_ERR_INVALID_ARG;
                }
                frc = archive_write_set_format_option(a, "zip", "encryption", "aes256");
                if (frc != ARCHIVE_OK) {
                    bld_diag_set_error("zip_aes256", BLD_ERR_UNSUPPORTED, archive_error_string(a));
                    archive_write_free(a);
                    return BLD_ERR_UNSUPPORTED;
                }
                frc = archive_write_set_passphrase(a, opts->password);
                if (frc != ARCHIVE_OK) {
                    bld_diag_set_error("zip_aes256", BLD_ERR_BAD_PASSWORD, archive_error_string(a));
                    archive_write_free(a);
                    return BLD_ERR_BAD_PASSWORD;
                }
            }
            break;

        case BLD_FMT_TAR:
            frc = archive_write_set_format_pax_restricted(a);
            if (frc == ARCHIVE_OK) frc = archive_write_add_filter_none(a);
            break;

        case BLD_FMT_TAR_GZ:
            frc = archive_write_set_format_pax_restricted(a);
            if (frc == ARCHIVE_OK) frc = archive_write_add_filter_gzip(a);
            if (frc == ARCHIVE_OK) {
                snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(opts->level, 1, 9));
                (void)archive_write_set_filter_option(a, "gzip", "compression-level", lvl_str);
            }
            break;

        case BLD_FMT_TAR_BZ2:
            frc = archive_write_set_format_pax_restricted(a);
            if (frc == ARCHIVE_OK) frc = archive_write_add_filter_bzip2(a);
            if (frc == ARCHIVE_OK) {
                snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(opts->level, 1, 9));
                (void)archive_write_set_filter_option(a, "bzip2", "compression-level", lvl_str);
            }
            break;

        case BLD_FMT_TAR_XZ:
            frc = archive_write_set_format_pax_restricted(a);
            if (frc == ARCHIVE_OK) frc = archive_write_add_filter_xz(a);
            if (frc == ARCHIVE_OK) {
                snprintf(lvl_str, sizeof(lvl_str), "%d", clamp_level(opts->level, 0, 9));
                (void)archive_write_set_filter_option(a, "xz", "compression-level", lvl_str);
            }
            break;

        case BLD_FMT_XAR:
            frc = archive_write_set_format_xar(a);
            break;

        case BLD_FMT_ISO9660:
            frc = archive_write_set_format_iso9660(a);
            break;

        case BLD_FMT_7Z:
            frc = archive_write_set_format_7zip(a);
            break;

        default:
            archive_write_free(a);
            bld_diag_set_error("archive_create", BLD_ERR_UNSUPPORTED, "unsupported format for libarchive writer");
            return BLD_ERR_UNSUPPORTED;
    }

    if (frc != ARCHIVE_OK) {
        bld_diag_set_error("archive_create", BLD_ERR_ARCHIVE, archive_error_string(a));
        archive_write_free(a);
        return BLD_ERR_ARCHIVE;
    }

    if (archive_write_open_filename(a, archive_path) != ARCHIVE_OK) {
        bld_diag_set_error("archive_create", BLD_ERR_IO, archive_error_string(a));
        archive_write_free(a);
        return BLD_ERR_IO;
    }

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        archive_write_close(a);
        archive_write_free(a);
        (void)unlink(archive_path);
        return BLD_ERR_NOMEM;
    }

    uint64_t total_bytes = 0;
    for (size_t i = 0; i < input_count; i++) {
        total_bytes += calc_input_total_bytes(input_paths[i]);
    }

    bld_archive_stats local_stats;
    memset(&local_stats, 0, sizeof(local_stats));
    local_stats.checksum_fnv32 = 2166136261u;

    write_ctx wctx = {
        .a = a,
        .buf = buf,
        .strip_mac = opts->strip_mac_metadata,
        .total_bytes = total_bytes,
        .done_bytes = 0,
        .progress_cb = opts->progress_cb,
        .progress_ctx = opts->progress_ctx,
        .stats = &local_stats
    };

    int32_t rc = BLD_OK;
    for (size_t i = 0; i < input_count && rc == BLD_OK; i++) {
        const char *inp = input_paths[i];
        if (!inp || !inp[0]) {
            rc = BLD_ERR_INVALID_ARG;
            break;
        }
        /* Trim trailing slashes when deriving root entry name. */
        char trimmed[PATH_MAX];
        size_t len = strlen(inp);
        if (len >= sizeof(trimmed)) {
            rc = BLD_ERR_INVALID_ARG;
            break;
        }
        memcpy(trimmed, inp, len + 1u);
        while (len > 1u && trimmed[len - 1u] == '/') {
            trimmed[--len] = '\0';
        }
        const char *arc_root = path_basename(trimmed);
        if (!arc_root || !arc_root[0]) {
            rc = BLD_ERR_INVALID_ARG;
            break;
        }
        rc = write_tree_to_archive(&wctx, trimmed, arc_root);
    }

    free(buf);
    if (archive_write_close(a) != ARCHIVE_OK && rc == BLD_OK) {
        bld_diag_set_error("archive_write_close", BLD_ERR_ARCHIVE, archive_error_string(a));
        rc = BLD_ERR_ARCHIVE;
    }
    archive_write_free(a);

    if (rc != BLD_OK) {
        (void)unlink(archive_path);
        return rc;
    }

    struct stat ost;
    if (lstat(archive_path, &ost) == 0 && ost.st_size >= 0) {
        local_stats.packed_bytes = (uint64_t)ost.st_size;
    }
    if (has_pw && fmt == BLD_FMT_ZIP) {
        local_stats.encrypted_count = local_stats.file_count;
    }

    if (opts->verify_after) {
        bld_archive_stats vstats;
        int32_t vrc = bld_archive_verify(archive_path, fmt, opts->password, opts->progress_cb, opts->progress_ctx, &vstats);
        if (vrc != BLD_OK) {
            return vrc;
        }
    }

    if (stats_out) *stats_out = local_stats;
    return BLD_OK;
}

static int32_t make_secure_tmp_tar(char *path_out, size_t path_cap) {
    char tmpl[] = "/tmp/bld_tar_XXXXXX";
    if (!path_out || path_cap < sizeof(tmpl)) {
        return BLD_ERR_INVALID_ARG;
    }
    mode_t old_umask = umask(0077);
    int fd = mkstemp(tmpl);
    umask(old_umask);
    if (fd < 0) {
        bld_diag_set_error("tmp_tar", BLD_ERR_IO, strerror(errno));
        return BLD_ERR_IO;
    }
    (void)fchmod(fd, 0600);
    close(fd);
    memcpy(path_out, tmpl, sizeof(tmpl));
    return BLD_OK;
}

static int32_t list_aar_streaming(
    const char        *archive_path,
    const char        *password,
    bld_entry_fn       entry_cb,
    void              *entry_ctx,
    bld_archive_stats *stats_out
) {
    char pw_file[64];
    pw_file[0] = '\0';
    int has_pw = (password && password[0]);
    if (has_pw) {
        if (strlen(password) < BLD_AEA_MIN_PW_LEN) {
            return BLD_ERR_PASSWORD_SHORT;
        }
        int32_t prc = bld_secret_tmpfile_create(password, pw_file, sizeof(pw_file));
        if (prc != BLD_OK) return prc;
    }

    const char *argv[8];
    size_t argc = 0;
    argv[argc++] = "/usr/bin/aa";
    argv[argc++] = "list";
    argv[argc++] = "-i";
    argv[argc++] = archive_path;
    if (has_pw) {
        argv[argc++] = "-password";
        argv[argc++] = pw_file;
    }
    argv[argc] = NULL;

    int out_pipe[2] = { -1, -1 };
    int err_pipe[2] = { -1, -1 };
    if (pipe(out_pipe) != 0 || pipe(err_pipe) != 0) {
        if (out_pipe[0] >= 0) close(out_pipe[0]);
        if (out_pipe[1] >= 0) close(out_pipe[1]);
        if (err_pipe[0] >= 0) close(err_pipe[0]);
        if (err_pipe[1] >= 0) close(err_pipe[1]);
        if (pw_file[0]) bld_secret_tmpfile_destroy(pw_file);
        return BLD_ERR_IO;
    }

    int devnull_fd = open("/dev/null", O_RDONLY);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    if (devnull_fd >= 0) posix_spawn_file_actions_adddup2(&fa, devnull_fd, STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&fa, out_pipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&fa, err_pipe[1], STDERR_FILENO);

    pid_t pid = -1;
    int sp = posix_spawn(&pid, argv[0], &fa, NULL, (char *const *)(uintptr_t)argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    if (devnull_fd >= 0) close(devnull_fd);
    close(out_pipe[1]);
    close(err_pipe[1]);

    if (sp != 0) {
        close(out_pipe[0]);
        close(err_pipe[0]);
        if (pw_file[0]) bld_secret_tmpfile_destroy(pw_file);
        bld_diag_set_error("aa_list", BLD_ERR_EXEC, strerror(sp));
        return BLD_ERR_EXEC;
    }

    char *line = NULL;
    size_t line_cap = 0;
    size_t line_len = 0;
    char chunk[4096];
    uint64_t count = 0;
    int32_t rc = BLD_OK;

    for (;;) {
        ssize_t r = read(out_pipe[0], chunk, sizeof(chunk));
        if (r < 0) {
            if (errno == EINTR) continue;
            rc = BLD_ERR_IO;
            break;
        }
        if (r == 0) break;
        for (ssize_t i = 0; i < r; i++) {
            char c = chunk[i];
            if (c == '\n') {
                if (line && line_len > 0) {
                    line[line_len] = '\0';
                    count++;
                    if (entry_cb) {
                        bld_entry e;
                        memset(&e, 0, sizeof(e));
                        snprintf(e.path, sizeof(e.path), "%s", line);
                        if (entry_cb(entry_ctx, &e) != 0) {
                            rc = BLD_ERR_CANCELLED;
                            (void)kill(pid, SIGTERM);
                            break;
                        }
                    }
                }
                line_len = 0;
            } else if (c != '\r') {
                if (line_len + 2u > line_cap) {
                    size_t ncap = (line_cap == 0) ? 1024u : (line_cap * 2u);
                    if (ncap > 65536u) {
                        continue; /* clamp runaway single line */
                    }
                    char *nline = (char *)realloc(line, ncap);
                    if (!nline) {
                        rc = BLD_ERR_NOMEM;
                        (void)kill(pid, SIGTERM);
                        break;
                    }
                    line = nline;
                    line_cap = ncap;
                }
                line[line_len++] = c;
            }
        }
        if (rc != BLD_OK) break;
    }

    if (rc == BLD_OK && line && line_len > 0) {
        line[line_len] = '\0';
        count++;
        if (entry_cb) {
            bld_entry e;
            memset(&e, 0, sizeof(e));
            snprintf(e.path, sizeof(e.path), "%s", line);
            if (entry_cb(entry_ctx, &e) != 0) {
                rc = BLD_ERR_CANCELLED;
            }
        }
    }
    free(line);
    close(out_pipe[0]);

    char ebuf[512];
    ebuf[0] = '\0';
    ssize_t er = read(err_pipe[0], ebuf, sizeof(ebuf) - 1u);
    if (er > 0) ebuf[er] = '\0';
    close(err_pipe[0]);

    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    if (pw_file[0]) bld_secret_tmpfile_destroy(pw_file);

    if (rc == BLD_OK) {
        if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
            if (str_contains_ci(ebuf, "password") || str_contains_ci(ebuf, "decrypt") || str_contains_ci(ebuf, "auth")) {
                rc = BLD_ERR_BAD_PASSWORD;
            } else {
                rc = BLD_ERR_EXEC;
            }
            bld_diag_set_error("aa_list", rc, ebuf);
        }
    }
    if (stats_out) stats_out->entry_count = count;
    return rc;
}

int32_t bld_archive_create(
    const char             *archive_path,
    const char             *const *input_paths,
    size_t                  input_count,
    const bld_create_opts  *opts,
    bld_archive_stats      *stats_out
) {
    if (!archive_path || !opts) {
        return BLD_ERR_INVALID_ARG;
    }
    int32_t fmt = (opts->format == BLD_FMT_AUTO) ? detect_format_by_path(archive_path) : opts->format;
    int32_t rc = BLD_OK;

    if (fmt == BLD_FMT_AAR) {
        rc = create_aar_via_cli(archive_path, input_paths, input_count, opts);
    } else if (fmt == BLD_FMT_AEA) {
        rc = create_aea_via_cli(archive_path, input_paths, input_count, opts);
    } else if (fmt == BLD_FMT_DMG) {
        rc = create_dmg_via_cli(archive_path, input_paths, input_count, opts);
    } else if (fmt == BLD_FMT_7Z && ((opts->password && opts->password[0]) || opts->encrypt_mode == BLD_ENC_AES256_7Z)) {
        char tool_path[BLD_TOOL_PATH_MAX];
        if (bld_tool_find_path(BLD_TOOL_7ZZ, tool_path, sizeof(tool_path)) == BLD_OK ||
            bld_tool_find_path(BLD_TOOL_7Z, tool_path, sizeof(tool_path)) == BLD_OK) {
            rc = create_7z_via_tool(tool_path, archive_path, input_paths, input_count, opts);
        } else {
            /* Fail closed: NEVER fall back to libarchive 7z writer with a password! */
            bld_diag_set_error("archive_create", BLD_ERR_UNSUPPORTED,
                "encrypted 7z requires 7zz (brew install sevenzip); libarchive silently writes enc=0");
            return BLD_ERR_UNSUPPORTED;
        }
    } else if (fmt == BLD_FMT_TAR_ZST) {
        /* Build unpredictable 0600 temporary .tar then compress via detected zstd CLI. */
        char tmp_tar[64];
        rc = make_secure_tmp_tar(tmp_tar, sizeof(tmp_tar));
        if (rc != BLD_OK) return rc;
        bld_create_opts tar_opts = *opts;
        tar_opts.format = BLD_FMT_TAR;
        tar_opts.verify_after = 0;
        rc = bld_archive_create_libarchive(tmp_tar, input_paths, input_count, &tar_opts, stats_out);
        if (rc == BLD_OK) {
            rc = delegate_cli_stream(BLD_TOOL_ZSTD, tmp_tar, archive_path, 1, opts->level);
        }
        (void)unlink(tmp_tar);
    } else {
        /* bld_archive_create_libarchive handles opts->verify_after internally. */
        return bld_archive_create_libarchive(archive_path, input_paths, input_count, opts, stats_out);
    }

    /* Enforce verify_after for ALL delegated formats (AAR, AEA, DMG, 7Z, TAR_ZST). */
    if (rc == BLD_OK && opts->verify_after) {
        bld_archive_stats vstats;
        int32_t vrc = bld_archive_verify(archive_path, fmt, opts->password, opts->progress_cb, opts->progress_ctx, &vstats);
        if (vrc != BLD_OK) {
            return vrc;
        }
    }
    return rc;
}

static struct archive *open_reader(const char *archive_path, int32_t format, const char *password, int32_t *err_out) {
    struct archive *a = archive_read_new();
    if (!a) {
        if (err_out) *err_out = BLD_ERR_NOMEM;
        return NULL;
    }
    (void)archive_read_support_filter_gzip(a);
    (void)archive_read_support_filter_bzip2(a);
    (void)archive_read_support_filter_xz(a);
    (void)archive_read_support_filter_lzma(a);
    (void)archive_read_support_filter_lzip(a);

    if (format == BLD_FMT_ISO9660) {
        (void)archive_read_support_format_iso9660(a);
    } else if (format == BLD_FMT_ZIP) {
        (void)archive_read_support_format_zip(a);
    } else if (format == BLD_FMT_TAR || format == BLD_FMT_TAR_GZ || format == BLD_FMT_TAR_BZ2 || format == BLD_FMT_TAR_XZ) {
        (void)archive_read_support_format_tar(a);
    } else if (format == BLD_FMT_XAR) {
        (void)archive_read_support_format_xar(a);
    } else if (format == BLD_FMT_7Z) {
        (void)archive_read_support_format_7zip(a);
    } else if (format == BLD_FMT_RAR) {
        (void)archive_read_support_format_rar(a);
        (void)archive_read_support_format_rar5(a);
    } else {
        (void)archive_read_support_format_all(a);
    }

    if (password && password[0]) {
        (void)archive_read_add_passphrase(a, password);
    }

    /* Block size 256 KB (> 64 KB required for iso9660!). */
    if (archive_read_open_filename(a, archive_path, BLD_STREAM_BUF_SIZE) != ARCHIVE_OK) {
        bld_diag_set_error("archive_open", BLD_ERR_ARCHIVE, archive_error_string(a));
        archive_read_free(a);
        if (err_out) *err_out = BLD_ERR_ARCHIVE;
        return NULL;
    }
    return a;
}

/* ============================================================================
 * ZIP Central Directory Index (per-entry packed_size enrichment, zero-trust)
 * ========================================================================== */

#define BLD_ZIP_SIG_EOCD       0x06054b50u
#define BLD_ZIP_SIG_ZIP64_LOC  0x07064b50u
#define BLD_ZIP_SIG_ZIP64_EOCD 0x06064b50u
#define BLD_ZIP_SIG_CDH        0x02014b50u
#define BLD_ZIP_MAX_EOCD_SCAN  65557u              /* 22-byte EOCD + 65535-byte comment */
#define BLD_ZIP_MAX_CD_ENTRIES 200000u             /* bounded entry cap */
#define BLD_ZIP_MAX_CD_BYTES   (64u * 1024u * 1024u) /* bounded CD allocation cap */
#define BLD_ZIP_INVALID_IDX    UINT32_MAX

static uint16_t zip_rd16(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t zip_rd32(const uint8_t *p) {
    return ((uint32_t)p[0]) |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static uint64_t zip_rd64(const uint8_t *p) {
    return ((uint64_t)zip_rd32(p)) | ((uint64_t)zip_rd32(p + 4u) << 32);
}

static int zip_pread_exact(int fd, uint8_t *buf, size_t len, uint64_t off) {
    if (off > (uint64_t)INT64_MAX || len > (uint64_t)INT64_MAX - off) {
        return 0;
    }
    size_t got = 0;
    while (got < len) {
        ssize_t r = pread(fd, buf + got, len - got, (off_t)(off + (uint64_t)got));
        if (r < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (r == 0) return 0;
        got += (size_t)r;
    }
    return 1;
}

typedef struct zip_cd_entry {
    uint32_t name_off;    /* byte offset into cd_buf */
    uint32_t next_dup;    /* next entry with identical path, or BLD_ZIP_INVALID_IDX */
    int64_t  packed_size;
    int64_t  uncomp_size;
    uint16_t name_len;
    uint8_t  used;
    uint8_t  pad;
} zip_cd_entry;

typedef struct zip_cd_map {
    uint8_t      *cd_buf;
    size_t        cd_size;
    zip_cd_entry *entries;
    size_t        entry_count;
    uint32_t     *buckets;
    size_t        bucket_cap; /* power of two */
    int           ok;
} zip_cd_map;

static void zip_cd_map_destroy(zip_cd_map *m) {
    if (!m) return;
    free(m->cd_buf);
    free(m->entries);
    free(m->buckets);
    memset(m, 0, sizeof(*m));
}

static int zip_cd_map_insert_head(zip_cd_map *m, uint32_t idx) {
    const zip_cd_entry *e = &m->entries[idx];
    const uint8_t *name = m->cd_buf + e->name_off;
    uint32_t h = fnv1a_update(2166136261u, name, (size_t)e->name_len);
    size_t mask = m->bucket_cap - 1u;
    size_t slot = (size_t)h & mask;
    for (size_t probe = 0; probe < m->bucket_cap; probe++) {
        uint32_t cur = m->buckets[slot];
        if (cur == BLD_ZIP_INVALID_IDX) {
            m->entries[idx].next_dup = BLD_ZIP_INVALID_IDX;
            m->buckets[slot] = idx;
            return 1;
        }
        const zip_cd_entry *ce = &m->entries[cur];
        if (ce->name_len == e->name_len &&
            memcmp(m->cd_buf + ce->name_off, name, (size_t)e->name_len) == 0) {
            /* Reverse-order insertion puts the first CD occurrence at head (O(1)). */
            m->entries[idx].next_dup = cur;
            m->buckets[slot] = idx;
            return 1;
        }
        slot = (slot + 1u) & mask;
    }
    return 0;
}

static int zip_cd_map_take_exact(
    zip_cd_map *m,
    const char *path,
    size_t      path_len,
    int         add_trailing_slash,
    int64_t    *packed_out,
    int64_t    *uncomp_out
) {
    if (!m || !m->ok || !path || path_len == 0 || m->bucket_cap == 0) {
        return 0;
    }
    size_t want_len = path_len + (add_trailing_slash ? 1u : 0u);
    if (want_len > 65535u) {
        return 0;
    }
    uint32_t h = fnv1a_update(2166136261u, (const uint8_t *)path, path_len);
    if (add_trailing_slash) {
        uint8_t slash = '/';
        h = fnv1a_update(h, &slash, 1u);
    }
    size_t mask = m->bucket_cap - 1u;
    size_t slot = (size_t)h & mask;
    for (size_t probe = 0; probe < m->bucket_cap; probe++) {
        uint32_t idx = m->buckets[slot];
        if (idx == BLD_ZIP_INVALID_IDX) {
            return 0;
        }
        zip_cd_entry *e = &m->entries[idx];
        const uint8_t *ename = m->cd_buf + e->name_off;
        if ((size_t)e->name_len == want_len &&
            memcmp(ename, path, path_len) == 0 &&
            (!add_trailing_slash || ename[path_len] == '/')) {
            if (e->used) {
                return 0;
            }
            if (packed_out) *packed_out = e->packed_size;
            if (uncomp_out) *uncomp_out = e->uncomp_size;
            /* Never clear an open-addressed slot to INVALID_IDX (preserves probe chains). */
            if (e->next_dup != BLD_ZIP_INVALID_IDX) {
                m->buckets[slot] = e->next_dup;
            } else {
                e->used = 1u;
            }
            return 1;
        }
        slot = (slot + 1u) & mask;
    }
    return 0;
}

static int zip_cd_map_take(
    zip_cd_map *m,
    const char *path,
    size_t      path_len,
    int32_t     is_dir,
    int64_t    *packed_out,
    int64_t    *uncomp_out
) {
    if (zip_cd_map_take_exact(m, path, path_len, 0, packed_out, uncomp_out)) {
        return 1;
    }
    if (is_dir && path_len > 0 && path[path_len - 1u] != '/') {
        return zip_cd_map_take_exact(m, path, path_len, 1, packed_out, uncomp_out);
    }
    return 0;
}

/* Best-effort, strictly bounds-checked ZIP/ZIP64 Central Directory parser.
 * Returns 1 on success, 0 on any format mismatch/corruption/limit without failing listing. */
static int zip_cd_map_load(const char *archive_path, zip_cd_map *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));
    if (!archive_path || !archive_path[0]) return 0;

    int fd = open(archive_path, O_RDONLY);
    if (fd < 0) return 0;

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 22) {
        close(fd);
        return 0;
    }
    uint64_t file_size = (uint64_t)st.st_size;
    size_t tail_len = (file_size < (uint64_t)BLD_ZIP_MAX_EOCD_SCAN)
        ? (size_t)file_size
        : (size_t)BLD_ZIP_MAX_EOCD_SCAN;

    uint8_t *tail = (uint8_t *)malloc(tail_len);
    if (!tail) {
        close(fd);
        return 0;
    }
    uint64_t tail_off = file_size - (uint64_t)tail_len;
    if (!zip_pread_exact(fd, tail, tail_len, tail_off)) {
        free(tail);
        close(fd);
        return 0;
    }

    /* Search backwards for valid EOCD whose comment reaches EOF exactly. */
    int found_eocd = 0;
    size_t eocd_pos = 0;
    for (size_t i = tail_len - 22u; ; i--) {
        if (zip_rd32(tail + i) == BLD_ZIP_SIG_EOCD) {
            uint16_t comment_len = zip_rd16(tail + i + 20u);
            if (i + 22u + (size_t)comment_len == tail_len) {
                found_eocd = 1;
                eocd_pos = i;
                break;
            }
        }
        if (i == 0) break;
    }
    if (!found_eocd) {
        free(tail);
        close(fd);
        return 0;
    }

    const uint8_t *eocd = tail + eocd_pos;
    uint64_t eocd_file_off = tail_off + (uint64_t)eocd_pos;

    uint16_t disk_no           = zip_rd16(eocd + 4u);
    uint16_t cd_disk           = zip_rd16(eocd + 6u);
    uint16_t entries_this_disk = zip_rd16(eocd + 8u);
    uint16_t total_entries_16  = zip_rd16(eocd + 10u);
    uint32_t cd_size_32        = zip_rd32(eocd + 12u);
    uint32_t cd_offset_32      = zip_rd32(eocd + 16u);

    int needs_z64 = (disk_no == 0xFFFFu || cd_disk == 0xFFFFu ||
                     entries_this_disk == 0xFFFFu || total_entries_16 == 0xFFFFu ||
                     cd_size_32 == 0xFFFFFFFFu || cd_offset_32 == 0xFFFFFFFFu);

    uint64_t total_entries = (uint64_t)total_entries_16;
    uint64_t disk_entries  = (uint64_t)entries_this_disk;
    uint64_t cd_size       = (uint64_t)cd_size_32;
    uint64_t cd_offset     = (uint64_t)cd_offset_32;
    uint64_t cd_end_limit  = eocd_file_off;
    int used_z64 = 0;

    if (eocd_file_off >= 20u) {
        uint8_t loc[20];
        uint64_t loc_off = eocd_file_off - 20u;
        int got_loc = 0;
        if (eocd_pos >= 20u) {
            memcpy(loc, eocd - 20u, sizeof(loc));
            got_loc = 1;
        } else {
            got_loc = zip_pread_exact(fd, loc, sizeof(loc), loc_off);
        }
        if (got_loc && zip_rd32(loc) == BLD_ZIP_SIG_ZIP64_LOC) {
            uint32_t loc_cd_disk     = zip_rd32(loc + 4u);
            uint64_t z64_eocd_off    = zip_rd64(loc + 8u);
            uint32_t loc_total_disks = zip_rd32(loc + 16u);
            uint8_t z64[56];
            if (loc_cd_disk == 0u && loc_total_disks <= 1u &&
                z64_eocd_off <= loc_off &&
                (loc_off - z64_eocd_off) >= 56u &&
                zip_pread_exact(fd, z64, sizeof(z64), z64_eocd_off) &&
                zip_rd32(z64) == BLD_ZIP_SIG_ZIP64_EOCD) {
                uint64_t z64_rec_size = zip_rd64(z64 + 4u);
                uint32_t z64_disk_no  = zip_rd32(z64 + 16u);
                uint32_t z64_cd_disk  = zip_rd32(z64 + 20u);
                if (z64_rec_size >= 44u &&
                    z64_rec_size <= (loc_off - z64_eocd_off) - 12u &&
                    z64_disk_no == 0u && z64_cd_disk == 0u) {
                    disk_entries  = zip_rd64(z64 + 24u);
                    total_entries = zip_rd64(z64 + 32u);
                    cd_size       = zip_rd64(z64 + 40u);
                    cd_offset     = zip_rd64(z64 + 48u);
                    cd_end_limit  = z64_eocd_off;
                    used_z64      = 1;
                }
            }
        }
    }

    free(tail);
    tail = NULL;

    if (needs_z64 && !used_z64) {
        close(fd);
        return 0;
    }
    if (!used_z64 && (disk_no != 0u || cd_disk != 0u)) {
        close(fd);
        return 0;
    }
    if (disk_entries != total_entries ||
        total_entries > (uint64_t)BLD_ZIP_MAX_CD_ENTRIES ||
        cd_size > (uint64_t)BLD_ZIP_MAX_CD_BYTES ||
        cd_size > cd_end_limit ||
        cd_offset > cd_end_limit - cd_size) {
        close(fd);
        return 0;
    }
    if (total_entries == 0u || cd_size == 0u) {
        close(fd);
        return 0;
    }
    if (total_entries > cd_size / 46u) {
        close(fd);
        return 0;
    }

    uint8_t *cd_buf = (uint8_t *)malloc((size_t)cd_size);
    if (!cd_buf) {
        close(fd);
        return 0;
    }
    int got_cd = zip_pread_exact(fd, cd_buf, (size_t)cd_size, cd_offset);
    close(fd);
    if (!got_cd) {
        free(cd_buf);
        return 0;
    }

    size_t entry_cap = (size_t)total_entries;
    size_t bucket_cap = 16u;
    while (bucket_cap < entry_cap * 2u) {
        bucket_cap *= 2u;
    }

    zip_cd_entry *entries = (zip_cd_entry *)calloc(entry_cap, sizeof(zip_cd_entry));
    uint32_t *buckets = (uint32_t *)malloc(bucket_cap * sizeof(uint32_t));
    if (!entries || !buckets) {
        free(cd_buf);
        free(entries);
        free(buckets);
        return 0;
    }
    for (size_t i = 0; i < bucket_cap; i++) {
        buckets[i] = BLD_ZIP_INVALID_IDX;
    }

    zip_cd_map map = {
        .cd_buf = cd_buf,
        .cd_size = (size_t)cd_size,
        .entries = entries,
        .entry_count = 0,
        .buckets = buckets,
        .bucket_cap = bucket_cap,
        .ok = 0
    };

    size_t pos = 0;
    uint64_t parsed = 0;
    while (pos < (size_t)cd_size && parsed < total_entries) {
        size_t rem = (size_t)cd_size - pos;
        if (rem < 46u) {
            zip_cd_map_destroy(&map);
            return 0;
        }
        const uint8_t *hdr = cd_buf + pos;
        if (zip_rd32(hdr) != BLD_ZIP_SIG_CDH) {
            zip_cd_map_destroy(&map);
            return 0;
        }
        uint32_t comp32      = zip_rd32(hdr + 20u);
        uint32_t uncomp32    = zip_rd32(hdr + 24u);
        uint16_t name_len    = zip_rd16(hdr + 28u);
        uint16_t extra_len   = zip_rd16(hdr + 30u);
        uint16_t comment_len = zip_rd16(hdr + 32u);

        size_t rec_len = 46u + (size_t)name_len + (size_t)extra_len + (size_t)comment_len;
        if (rec_len > rem) {
            zip_cd_map_destroy(&map);
            return 0;
        }

        uint64_t comp_size   = (uint64_t)comp32;
        uint64_t uncomp_size = (uint64_t)uncomp32;
        int need_z64_uncomp  = (uncomp32 == 0xFFFFFFFFu);
        int need_z64_comp    = (comp32 == 0xFFFFFFFFu);
        int got_z64_uncomp   = 0;
        int got_z64_comp     = 0;

        if (need_z64_uncomp || need_z64_comp) {
            const uint8_t *extra = hdr + 46u + (size_t)name_len;
            size_t epos = 0;
            while (epos < (size_t)extra_len) {
                if ((size_t)extra_len - epos < 4u) {
                    zip_cd_map_destroy(&map);
                    return 0;
                }
                uint16_t tag = zip_rd16(extra + epos);
                uint16_t dsz = zip_rd16(extra + epos + 2u);
                epos += 4u;
                if ((size_t)dsz > (size_t)extra_len - epos) {
                    zip_cd_map_destroy(&map);
                    return 0;
                }
                if (tag == 0x0001u) {
                    /* APPNOTE 4.5.3: fields appear only when matching 32-bit field is 0xFFFFFFFF. */
                    size_t zoff = 0;
                    if (need_z64_uncomp) {
                        if ((size_t)dsz - zoff < 8u) {
                            zip_cd_map_destroy(&map);
                            return 0;
                        }
                        uncomp_size = zip_rd64(extra + epos + zoff);
                        zoff += 8u;
                        got_z64_uncomp = 1;
                    }
                    if (need_z64_comp) {
                        if ((size_t)dsz - zoff < 8u) {
                            zip_cd_map_destroy(&map);
                            return 0;
                        }
                        comp_size = zip_rd64(extra + epos + zoff);
                        zoff += 8u;
                        got_z64_comp = 1;
                    }
                    break;
                }
                epos += (size_t)dsz;
            }
            if ((need_z64_uncomp && !got_z64_uncomp) || (need_z64_comp && !got_z64_comp)) {
                zip_cd_map_destroy(&map);
                return 0;
            }
        }

        if (comp_size > (uint64_t)INT64_MAX ||
            comp_size > file_size ||
            uncomp_size > (uint64_t)INT64_MAX) {
            zip_cd_map_destroy(&map);
            return 0;
        }

        if (name_len > 0u) {
            zip_cd_entry *ent = &map.entries[map.entry_count++];
            ent->name_off    = (uint32_t)(pos + 46u);
            ent->next_dup    = BLD_ZIP_INVALID_IDX;
            ent->packed_size = (int64_t)comp_size;
            ent->uncomp_size = (int64_t)uncomp_size;
            ent->name_len    = name_len;
            ent->used        = 0u;
            ent->pad         = 0u;
        }

        pos += rec_len;
        parsed++;
    }

    if (parsed != total_entries || pos != (size_t)cd_size) {
        zip_cd_map_destroy(&map);
        return 0;
    }

    /* Insert in reverse so duplicate filenames keep original CD order at head. */
    for (size_t i = map.entry_count; i > 0u; i--) {
        if (!zip_cd_map_insert_head(&map, (uint32_t)(i - 1u))) {
            zip_cd_map_destroy(&map);
            return 0;
        }
    }

    map.ok = 1;
    *out = map;
    return 1;
}

static int file_looks_like_zip(const char *path) {
    static const uint8_t pk_local[4] = { 0x50, 0x4b, 0x03, 0x04 };
    static const uint8_t pk_empty[4] = { 0x50, 0x4b, 0x05, 0x06 };
    static const uint8_t pk_span[4]  = { 0x50, 0x4b, 0x07, 0x08 };
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    uint8_t head[4];
    ssize_t r = read(fd, head, sizeof(head));
    close(fd);
    if (r != 4) return 0;
    return (memcmp(head, pk_local, 4u) == 0 ||
            memcmp(head, pk_empty, 4u) == 0 ||
            memcmp(head, pk_span, 4u) == 0);
}

int32_t bld_archive_list(
    const char        *archive_path,
    int32_t            format,
    const char        *password,
    bld_entry_fn       entry_cb,
    void              *entry_ctx,
    bld_archive_stats *stats_out
) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!archive_path || !archive_path[0]) {
        return BLD_ERR_INVALID_ARG;
    }
    int32_t fmt = (format == BLD_FMT_AUTO) ? detect_format_by_path(archive_path) : format;
#if !BLD_HAVE_MAC_BACKENDS
    if (fmt == BLD_FMT_AAR || fmt == BLD_FMT_AEA || fmt == BLD_FMT_DMG) {
        bld_diag_set_error("list", BLD_ERR_UNSUPPORTED, "Apple archive containers (.aar/.aea/.dmg) are macOS-only");
        return BLD_ERR_UNSUPPORTED;
    }
#endif
    if (fmt == BLD_FMT_AAR) {
        return list_aar_streaming(archive_path, password, entry_cb, entry_ctx, stats_out);
    }

    int32_t open_err = BLD_OK;
    struct archive *a = open_reader(archive_path, fmt, password, &open_err);
    if (!a) return open_err;

    zip_cd_map cd_map;
    memset(&cd_map, 0, sizeof(cd_map));
    if (fmt == BLD_FMT_ZIP || (fmt == BLD_FMT_AUTO && file_looks_like_zip(archive_path))) {
        (void)zip_cd_map_load(archive_path, &cd_map);
    }

    bld_archive_stats st;
    memset(&st, 0, sizeof(st));
    struct archive_entry *ae = NULL;
    int32_t rc = BLD_OK;
    uint64_t sum_packed_bytes = 0;
    int matched_packed_any = 0;

    for (;;) {
        int r = archive_read_next_header(a, &ae);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_OK) {
            rc = classify_libarchive_err(a, 0);
            bld_diag_set_error("archive_list", rc, archive_error_string(a));
            break;
        }

        bld_entry e;
        memset(&e, 0, sizeof(e));
        const char *p = archive_entry_pathname(ae);
        if (p) snprintf(e.path, sizeof(e.path), "%s", p);
        e.size = archive_entry_size_is_set(ae) ? archive_entry_size(ae) : 0;
        e.packed_size = -1; /* libarchive does not expose per-entry packed size portably */
        e.mtime = (int64_t)archive_entry_mtime(ae);
        e.mode = (uint32_t)archive_entry_mode(ae);
        unsigned int ft = archive_entry_filetype(ae);
        e.is_dir = (ft == S_IFDIR) ? 1 : 0;
        e.is_symlink = (ft == S_IFLNK) ? 1 : 0;
        e.is_encrypted = (archive_entry_is_encrypted(ae) ||
                          archive_entry_is_data_encrypted(ae) ||
                          archive_entry_is_metadata_encrypted(ae)) ? 1 : 0;
        if (e.is_symlink) {
            const char *lt = archive_entry_symlink(ae);
            if (lt) snprintf(e.link_target, sizeof(e.link_target), "%s", lt);
        }
        if (p && cd_map.ok) {
            int64_t pk = -1;
            int64_t unc = -1;
            if (zip_cd_map_take(&cd_map, p, strlen(p), e.is_dir, &pk, &unc)) {
                e.packed_size = pk;
                if (!archive_entry_size_is_set(ae) && unc >= 0) {
                    e.size = unc;
                }
                if (pk > 0 && (uint64_t)pk <= UINT64_MAX - sum_packed_bytes) {
                    sum_packed_bytes += (uint64_t)pk;
                    matched_packed_any = 1;
                }
            }
        }

        st.entry_count++;
        if (e.is_dir) st.dir_count++;
        else if (e.is_symlink) st.symlink_count++;
        else st.file_count++;
        if (e.is_encrypted) st.encrypted_count++;
        if (e.size > 0) st.total_bytes += (uint64_t)e.size;

        if (entry_cb && entry_cb(entry_ctx, &e) != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }
        (void)archive_read_data_skip(a);
    }

    int64_t fb = archive_filter_bytes(a, -1);
    st.packed_bytes = (fb > 0) ? (uint64_t)fb : 0u;
    if (st.packed_bytes == 0u && matched_packed_any) {
        st.packed_bytes = sum_packed_bytes;
    }
    zip_cd_map_destroy(&cd_map);
    (void)archive_read_close(a);
    archive_read_free(a);

    if (stats_out) *stats_out = st;
    return rc;
}

int32_t bld_archive_verify(
    const char        *archive_path,
    int32_t            format,
    const char        *password,
    bld_progress_fn    progress_cb,
    void              *progress_ctx,
    bld_archive_stats *stats_out
) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!archive_path || !archive_path[0]) {
        return BLD_ERR_INVALID_ARG;
    }
    int32_t fmt = (format == BLD_FMT_AUTO) ? detect_format_by_path(archive_path) : format;
#if !BLD_HAVE_MAC_BACKENDS
    if (fmt == BLD_FMT_AAR || fmt == BLD_FMT_AEA || fmt == BLD_FMT_DMG) {
        bld_diag_set_error("verify", BLD_ERR_UNSUPPORTED, "Apple archive containers (.aar/.aea/.dmg) are macOS-only");
        return BLD_ERR_UNSUPPORTED;
    }
#endif
    if (fmt == BLD_FMT_AEA) {
        if (!password || !password[0]) {
            bld_diag_set_error("aea_verify", BLD_ERR_BAD_PASSWORD, "AEA archive requires password");
            return BLD_ERR_BAD_PASSWORD;
        }
        if (strlen(password) < BLD_AEA_MIN_PW_LEN) {
            return BLD_ERR_PASSWORD_SHORT;
        }
        char pw_file[64];
        int32_t prc = bld_secret_tmpfile_create(password, pw_file, sizeof(pw_file));
        if (prc != BLD_OK) return prc;
        const char *argv[8] = {
            "/usr/bin/aea", "decrypt",
            "-password", pw_file,
            "-i", archive_path,
            "-o", "/dev/null"
        };
        char ebuf[512];
        bld_exec_result eres;
        int32_t rc = bld_exec_argv(argv, 8u, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
        bld_secret_tmpfile_destroy(pw_file);
        if (rc != BLD_OK) {
            if (str_contains_ci(ebuf, "hmac") || str_contains_ci(ebuf, "unlock") || str_contains_ci(ebuf, "password")) {
                rc = BLD_ERR_BAD_PASSWORD;
            }
            bld_diag_set_error("aea_verify", rc, ebuf);
        }
        return rc;
    }
    if (fmt == BLD_FMT_TAR_ZST) {
        char tmp_tar[64];
        int32_t rc = make_secure_tmp_tar(tmp_tar, sizeof(tmp_tar));
        if (rc != BLD_OK) return rc;
        rc = delegate_cli_stream(BLD_TOOL_ZSTD, archive_path, tmp_tar, 0, 0);
        if (rc == BLD_OK) {
            rc = bld_archive_verify(tmp_tar, BLD_FMT_TAR, NULL, progress_cb, progress_ctx, stats_out);
        }
        (void)unlink(tmp_tar);
        return rc;
    }
    if (fmt == BLD_FMT_DMG) {
        const char *argv[3] = { "/usr/bin/hdiutil", "verify", archive_path };
        char ebuf[512];
        bld_exec_result eres;
        int32_t rc = bld_exec_argv(argv, 3u, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
        if (rc != BLD_OK) bld_diag_set_error("dmg_verify", rc, ebuf);
        return rc;
    }
    if (fmt == BLD_FMT_AAR) {
        char pw_file[64];
        pw_file[0] = '\0';
        int has_pw = (password && password[0]);
        if (has_pw) {
            if (strlen(password) < BLD_AEA_MIN_PW_LEN) {
                return BLD_ERR_PASSWORD_SHORT;
            }
            int32_t prc = bld_secret_tmpfile_create(password, pw_file, sizeof(pw_file));
            if (prc != BLD_OK) return prc;
        }
        const char *argv[10];
        size_t argc = 0;
        argv[argc++] = "/usr/bin/aa";
        argv[argc++] = "convert";
        argv[argc++] = "-i";
        argv[argc++] = archive_path;
        argv[argc++] = "-o";
        argv[argc++] = "/dev/null";
        argv[argc++] = "-a";
        argv[argc++] = "raw";
        if (has_pw) {
            argv[argc++] = "-password";
            argv[argc++] = pw_file;
        }
        char ebuf[512];
        bld_exec_result eres;
        int32_t rc = bld_exec_argv(argv, argc, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 0, NULL, NULL, &eres);
        if (pw_file[0]) bld_secret_tmpfile_destroy(pw_file);
        if (rc != BLD_OK) {
            if (str_contains_ci(ebuf, "password") || str_contains_ci(ebuf, "decrypt") || str_contains_ci(ebuf, "auth")) {
                rc = BLD_ERR_BAD_PASSWORD;
            }
            bld_diag_set_error("aa_verify", rc, ebuf);
        }
        return rc;
    }

    struct stat ast;
    uint64_t total_archive_bytes = (lstat(archive_path, &ast) == 0 && ast.st_size > 0) ? (uint64_t)ast.st_size : 0;

    int32_t open_err = BLD_OK;
    struct archive *a = open_reader(archive_path, fmt, password, &open_err);
    if (!a) return open_err;

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        archive_read_free(a);
        return BLD_ERR_NOMEM;
    }

    bld_archive_stats st;
    memset(&st, 0, sizeof(st));
    st.checksum_fnv32 = 2166136261u;
    struct archive_entry *ae = NULL;
    int32_t rc = BLD_OK;

    for (;;) {
        int r = archive_read_next_header(a, &ae);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_OK) {
            rc = classify_libarchive_err(a, 0);
            bld_diag_set_error("archive_verify", rc, archive_error_string(a));
            break;
        }
        const char *name = archive_entry_pathname(ae);
        if (progress_cb && progress_cb(progress_ctx, (uint64_t)archive_filter_bytes(a, -1), total_archive_bytes, name ? name : "") != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }

        unsigned int ft = archive_entry_filetype(ae);
        int is_enc = (archive_entry_is_encrypted(ae) || archive_entry_is_data_encrypted(ae)) ? 1 : 0;
        st.entry_count++;
        if (ft == S_IFDIR) st.dir_count++;
        else if (ft == S_IFLNK) st.symlink_count++;
        else st.file_count++;
        if (is_enc) st.encrypted_count++;

        if (ft == S_IFREG) {
            if (is_enc && (!password || !password[0])) {
                rc = BLD_ERR_BAD_PASSWORD;
                bld_diag_set_error("archive_verify", rc, "encrypted entry requires password");
                break;
            }
            for (;;) {
                const void *blk = NULL;
                size_t blk_sz = 0;
                int64_t blk_off = 0;
                /* Use archive_read_data_block to avoid macOS libarchive 3.7.4 xar trailing-NUL read_data bug. */
                int br = archive_read_data_block(a, &blk, &blk_sz, &blk_off);
                if (br == ARCHIVE_EOF) break;
                if (br < ARCHIVE_OK) {
                    rc = classify_libarchive_err(a, is_enc);
                    bld_diag_set_error("archive_verify", rc, archive_error_string(a));
                    break;
                }
                if (blk && blk_sz > 0) {
                    st.total_bytes += (uint64_t)blk_sz;
                    st.checksum_fnv32 = fnv1a_update(st.checksum_fnv32, (const uint8_t *)blk, blk_sz);
                }
            }
            if (rc != BLD_OK) break;
        }
    }

    st.packed_bytes = (uint64_t)archive_filter_bytes(a, -1);
    free(buf);
    (void)archive_read_close(a);
    archive_read_free(a);

    if (stats_out) *stats_out = st;
    return rc;
}

int32_t bld_archive_extract(
    const char              *archive_path,
    const char              *dest_dir,
    const char              *const *target_paths,
    size_t                   target_count,
    const bld_extract_opts  *opts,
    bld_archive_stats       *stats_out
) {
    if (stats_out) memset(stats_out, 0, sizeof(*stats_out));
    if (!archive_path || !archive_path[0] || !dest_dir || !dest_dir[0] || !opts) {
        return BLD_ERR_INVALID_ARG;
    }

    /* Ensure destination directory exists and resolve its canonical realpath. */
    struct stat dst_st;
    if (stat(dest_dir, &dst_st) != 0) {
        if (errno == ENOENT) {
            if (mkdir(dest_dir, 0755) != 0) {
                bld_diag_set_error("archive_extract", BLD_ERR_IO, strerror(errno));
                return BLD_ERR_IO;
            }
        } else {
            bld_diag_set_error("archive_extract", BLD_ERR_IO, strerror(errno));
            return BLD_ERR_IO;
        }
    }
    char dest_real[PATH_MAX];
    if (!realpath(dest_dir, dest_real)) {
        bld_diag_set_error("archive_extract", BLD_ERR_IO, strerror(errno));
        return BLD_ERR_IO;
    }

    int32_t fmt = (opts->format == BLD_FMT_AUTO) ? detect_format_by_path(archive_path) : opts->format;
#if !BLD_HAVE_MAC_BACKENDS
    if (fmt == BLD_FMT_AAR || fmt == BLD_FMT_AEA || fmt == BLD_FMT_DMG) {
        bld_diag_set_error("extract", BLD_ERR_UNSUPPORTED, "Apple archive containers (.aar/.aea/.dmg) are macOS-only");
        return BLD_ERR_UNSUPPORTED;
    }
#endif
    struct stat ast;
    uint64_t total_archive_bytes = (lstat(archive_path, &ast) == 0 && ast.st_size > 0) ? (uint64_t)ast.st_size : 0;

    int32_t open_err = BLD_OK;
    struct archive *a = open_reader(archive_path, fmt, opts->password, &open_err);
    if (!a) return open_err;

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        archive_read_free(a);
        return BLD_ERR_NOMEM;
    }

    bld_archive_stats st;
    memset(&st, 0, sizeof(st));
    st.checksum_fnv32 = 2166136261u;
    struct archive_entry *ae = NULL;
    int32_t rc = BLD_OK;

    for (;;) {
        int r = archive_read_next_header(a, &ae);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_OK) {
            rc = classify_libarchive_err(a, 0);
            bld_diag_set_error("archive_extract", rc, archive_error_string(a));
            break;
        }

        const char *raw_name = archive_entry_pathname(ae);
        if (!raw_name || !bld_path_is_safe_extract(raw_name, strlen(raw_name))) {
            st.rejected_paths++;
            rc = BLD_ERR_ZIP_SLIP;
            bld_diag_set_error("zip_slip", rc, raw_name ? raw_name : "<empty>");
            break;
        }

        char rel_path[PATH_MAX];
        if (!strip_leading_dotslash(raw_name, rel_path, sizeof(rel_path))) {
            st.rejected_paths++;
            rc = BLD_ERR_ZIP_SLIP;
            bld_diag_set_error("zip_slip", rc, raw_name);
            break;
        }
        /* Re-check after stripping leading "./". */
        if (!bld_path_is_safe_extract(rel_path, strlen(rel_path))) {
            st.rejected_paths++;
            rc = BLD_ERR_ZIP_SLIP;
            bld_diag_set_error("zip_slip", rc, rel_path);
            break;
        }

        if (opts->strip_mac_metadata && bld_is_mac_metadata_path(rel_path)) {
            st.skipped_mac_meta++;
            (void)archive_read_data_skip(a);
            continue;
        }

        if (!path_is_selected(rel_path, target_paths, target_count)) {
            (void)archive_read_data_skip(a);
            continue;
        }

        if (opts->progress_cb && opts->progress_cb(opts->progress_ctx, (uint64_t)archive_filter_bytes(a, -1), total_archive_bytes, rel_path) != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }

        unsigned int ft = archive_entry_filetype(ae);
        int is_enc = (archive_entry_is_encrypted(ae) || archive_entry_is_data_encrypted(ae)) ? 1 : 0;

        char full_path[PATH_MAX];
        int pn = snprintf(full_path, sizeof(full_path), "%s/%s", dest_real, rel_path);
        if (pn <= 0 || (size_t)pn >= sizeof(full_path)) {
            rc = BLD_ERR_INVALID_ARG;
            break;
        }

        if (ft == S_IFDIR) {
            mode_t dir_mode = (mode_t)(archive_entry_mode(ae) & 0777u);
            /* Guarantee owner rwx during extraction so read-only dirs (e.g. iso9660 0555) can receive children. */
            dir_mode = (dir_mode ? dir_mode : 0755u) | 0700u;
            int drc = ensure_dir_no_symlink(dest_real, rel_path, dir_mode);
            if (drc != BLD_OK) {
                if (drc == BLD_ERR_ZIP_SLIP) st.rejected_paths++;
                rc = drc;
                bld_diag_set_error("archive_extract", rc, rel_path);
                break;
            }
            st.entry_count++;
            st.dir_count++;
            continue;
        }

        int prc = ensure_parent_dirs(dest_real, rel_path);
        if (prc != BLD_OK) {
            if (prc == BLD_ERR_ZIP_SLIP) st.rejected_paths++;
            rc = prc;
            bld_diag_set_error("archive_extract", rc, rel_path);
            break;
        }

        if (ft == S_IFLNK) {
            const char *lt = archive_entry_symlink(ae);
            if (!lt || !bld_symlink_target_is_safe(rel_path, lt)) {
                st.rejected_paths++;
                rc = BLD_ERR_ZIP_SLIP;
                bld_diag_set_error("symlink_escape", rc, rel_path);
                break;
            }
            if (opts->overwrite) (void)unlink(full_path);
            if (symlink(lt, full_path) != 0) {
                rc = BLD_ERR_IO;
                bld_diag_set_error("symlink", rc, strerror(errno));
                break;
            }
            st.entry_count++;
            st.symlink_count++;
            continue;
        }

        if (ft == S_IFREG) {
            if (is_enc && (!opts->password || !opts->password[0])) {
                rc = BLD_ERR_BAD_PASSWORD;
                bld_diag_set_error("archive_extract", rc, "encrypted entry requires password");
                break;
            }
            int flags = O_WRONLY | O_CREAT | O_NOFOLLOW | (opts->overwrite ? O_TRUNC : O_EXCL);
            mode_t mode = (mode_t)(archive_entry_mode(ae) & 0777u);
            if (mode == 0) mode = 0644;
            int out_fd = open(full_path, flags, mode);
            if (out_fd < 0) {
                rc = BLD_ERR_IO;
                bld_diag_set_error("open_extract", rc, strerror(errno));
                break;
            }

            int64_t file_pos = 0;
            for (;;) {
                const void *blk = NULL;
                size_t blk_sz = 0;
                int64_t blk_off = 0;
                /* Use archive_read_data_block to avoid macOS libarchive 3.7.4 xar trailing-NUL read_data bug. */
                int br = archive_read_data_block(a, &blk, &blk_sz, &blk_off);
                if (br == ARCHIVE_EOF) break;
                if (br < ARCHIVE_OK) {
                    rc = classify_libarchive_err(a, is_enc);
                    bld_diag_set_error("archive_extract", rc, archive_error_string(a));
                    break;
                }
                if (blk_off < 0) {
                    rc = BLD_ERR_CORRUPT;
                    bld_diag_set_error("archive_extract", rc, "negative block offset");
                    break;
                }
                if (blk_off != file_pos) {
                    if (lseek(out_fd, (off_t)blk_off, SEEK_SET) < 0) {
                        rc = BLD_ERR_IO;
                        bld_diag_set_error("lseek_extract", rc, strerror(errno));
                        break;
                    }
                    file_pos = blk_off;
                }
                size_t off = 0;
                while (off < blk_sz) {
                    ssize_t w = write(out_fd, (const uint8_t *)blk + off, blk_sz - off);
                    if (w < 0) {
                        if (errno == EINTR) continue;
                        rc = BLD_ERR_IO;
                        bld_diag_set_error("write_extract", rc, strerror(errno));
                        break;
                    }
                    off += (size_t)w;
                    file_pos += (int64_t)w;
                    st.total_bytes += (uint64_t)w;
                    st.checksum_fnv32 = fnv1a_update(st.checksum_fnv32, (const uint8_t *)blk + off - (size_t)w, (size_t)w);
                }
                if (rc != BLD_OK) break;
            }
            close(out_fd);
            if (rc != BLD_OK) {
                (void)unlink(full_path);
                break;
            }
            st.entry_count++;
            st.file_count++;
            if (is_enc) st.encrypted_count++;
        } else {
            /* Skip special device/FIFO entries safely. */
            (void)archive_read_data_skip(a);
        }
    }

    st.packed_bytes = (uint64_t)archive_filter_bytes(a, -1);
    free(buf);
    (void)archive_read_close(a);
    archive_read_free(a);

    if (stats_out) *stats_out = st;
    return rc;
}

/* ============================================================================
 * Flat Convenience Wrappers
 * ========================================================================== */

int32_t bld_archive_list_count(const char *archive_path, const char *password, int64_t *count_out) {
    if (count_out) *count_out = 0;
    bld_archive_stats st;
    int32_t rc = bld_archive_list(archive_path, BLD_FMT_AUTO, password, NULL, NULL, &st);
    if (rc == BLD_OK && count_out) {
        *count_out = (int64_t)st.entry_count;
    }
    return rc;
}

int32_t bld_archive_verify_simple(const char *archive_path, const char *password) {
    return bld_archive_verify(archive_path, BLD_FMT_AUTO, password, NULL, NULL, NULL);
}

int32_t bld_archive_create_simple(
    const char *archive_path,
    const char *input_path,
    int32_t     format,
    int32_t     level,
    int32_t     encrypt_mode,
    int32_t     strip_mac_metadata,
    const char *password
) {
    const char *inputs[1] = { input_path };
    bld_create_opts opts = {
        .format = format,
        .level = level,
        .encrypt_mode = encrypt_mode,
        .strip_mac_metadata = strip_mac_metadata,
        .verify_after = 0,
        .password = password,
        .progress_cb = NULL,
        .progress_ctx = NULL
    };
    return bld_archive_create(archive_path, inputs, 1u, &opts, NULL);
}

int32_t bld_archive_extract_simple(
    const char *archive_path,
    const char *dest_dir,
    int32_t     strip_mac_metadata,
    int32_t     overwrite,
    const char *password
) {
    bld_extract_opts opts = {
        .format = BLD_FMT_AUTO,
        .strip_mac_metadata = strip_mac_metadata,
        .overwrite = overwrite,
        .password = password,
        .progress_cb = NULL,
        .progress_ctx = NULL
    };
    return bld_archive_extract(archive_path, dest_dir, NULL, 0, &opts, NULL);
}
