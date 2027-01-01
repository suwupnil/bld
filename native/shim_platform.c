#include "bld_shim.h"
#include "bld_portable.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

/* ============================================================================
 * Diagnostics Buffer (thread-safe, copyable, zero secrets)
 * ========================================================================== */

static pthread_mutex_t g_diag_mu = PTHREAD_MUTEX_INITIALIZER;
static char            g_diag_buf[BLD_DIAG_MAX_LEN];
static size_t          g_diag_len = 0;
static char            g_last_err[512];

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

void bld_diag_clear(void) {
    pthread_mutex_lock(&g_diag_mu);
    g_diag_buf[0] = '\0';
    g_diag_len = 0;
    g_last_err[0] = '\0';
    pthread_mutex_unlock(&g_diag_mu);
}

static void diag_append_locked(const char *msg) {
    if (!msg || !msg[0]) {
        return;
    }
    size_t mlen = strlen(msg);
    int need_nl = (msg[mlen - 1] != '\n');
    size_t add = mlen + (need_nl ? 1u : 0u);
    if (add >= BLD_DIAG_MAX_LEN - 1u) {
        size_t keep = BLD_DIAG_MAX_LEN - 2u;
        memcpy(g_diag_buf, msg + (mlen - keep), keep);
        g_diag_buf[keep] = '\n';
        g_diag_buf[keep + 1u] = '\0';
        g_diag_len = keep + 1u;
        return;
    }
    if (g_diag_len + add >= BLD_DIAG_MAX_LEN) {
        size_t drop = (g_diag_len + add) - (BLD_DIAG_MAX_LEN - 1u);
        if (drop >= g_diag_len) {
            g_diag_len = 0;
        } else {
            memmove(g_diag_buf, g_diag_buf + drop, g_diag_len - drop);
            g_diag_len -= drop;
        }
    }
    memcpy(g_diag_buf + g_diag_len, msg, mlen);
    g_diag_len += mlen;
    if (need_nl) {
        g_diag_buf[g_diag_len++] = '\n';
    }
    g_diag_buf[g_diag_len] = '\0';
}

void bld_diag_append(const char *msg) {
    pthread_mutex_lock(&g_diag_mu);
    diag_append_locked(msg);
    pthread_mutex_unlock(&g_diag_mu);
}

void bld_diag_set_error(const char *context, int32_t err_code, const char *detail) {
    char line[512];
    const char *ctx = context ? context : "bld";
    const char *det = (detail && detail[0]) ? detail : "";
    if (det[0]) {
        snprintf(line, sizeof(line), "[%s] %s (%d): %s", ctx, bld_err_name(err_code), (int)err_code, det);
    } else {
        snprintf(line, sizeof(line), "[%s] %s (%d)", ctx, bld_err_name(err_code), (int)err_code);
    }
    pthread_mutex_lock(&g_diag_mu);
    snprintf(g_last_err, sizeof(g_last_err), "%s", line);
    diag_append_locked(line);
    pthread_mutex_unlock(&g_diag_mu);
}

size_t bld_diag_copy(char *dst, size_t dst_cap) {
    pthread_mutex_lock(&g_diag_mu);
    size_t len = g_diag_len;
    if (dst && dst_cap > 0) {
        size_t n = (len < dst_cap - 1u) ? len : (dst_cap - 1u);
        if (n > 0) {
            memcpy(dst, g_diag_buf, n);
        }
        dst[n] = '\0';
        len = n;
    }
    pthread_mutex_unlock(&g_diag_mu);
    return len;
}

size_t bld_diag_last_error(char *dst, size_t dst_cap) {
    pthread_mutex_lock(&g_diag_mu);
    size_t len = strlen(g_last_err);
    if (dst && dst_cap > 0) {
        size_t n = (len < dst_cap - 1u) ? len : (dst_cap - 1u);
        if (n > 0) {
            memcpy(dst, g_last_err, n);
        }
        dst[n] = '\0';
        len = n;
    }
    pthread_mutex_unlock(&g_diag_mu);
    return len;
}

/* ============================================================================
 * Monotonic Clock Helper
 * ========================================================================== */

static uint64_t monotonic_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)(ts.tv_nsec / 1000000L);
}

static void set_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
}

static void set_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
    }
}

static void close_fd(int *fd) {
    if (fd && *fd >= 0) {
        close(*fd);
        *fd = -1;
    }
}

/* Securely zero memory even under -O2. */
static void secure_zero(void *ptr, size_t len) {
    if (!ptr || len == 0) {
        return;
    }
    volatile unsigned char *p = (volatile unsigned char *)ptr;
    while (len--) {
        *p++ = 0;
    }
}

/* ============================================================================
 * Secret Temp File (mode 0600, wiped & unlinked on destroy)
 * ========================================================================== */

int32_t bld_secret_tmpfile_create(const char *secret, char *path_out, size_t path_cap) {
    if (!secret || !path_out || path_cap < 32u) {
        return BLD_ERR_INVALID_ARG;
    }
    size_t slen = strlen(secret);
    if (slen == 0) {
        return BLD_ERR_INVALID_ARG;
    }

    /* Use a per-OS temp directory (respects $TMPDIR on macOS/Linux). */
    const char *tmpdir = getenv("TMPDIR");
    if (!tmpdir || !tmpdir[0]) tmpdir = getenv("TEMP");
    if (!tmpdir || !tmpdir[0]) tmpdir = "/tmp";
    char tmpl[PATH_MAX];
    int tn = snprintf(tmpl, sizeof(tmpl), "%s/bld_pw_XXXXXX", tmpdir);
    if (tn <= 0 || (size_t)tn >= sizeof(tmpl) || path_cap < (size_t)tn + 1u) {
        return BLD_ERR_INVALID_ARG;
    }

    mode_t old_umask = umask(0077);
    int fd = mkstemp(tmpl);
    umask(old_umask);
    if (fd < 0) {
        bld_diag_set_error("secret_tmpfile", BLD_ERR_IO, strerror(errno));
        return BLD_ERR_IO;
    }
    (void)fchmod(fd, 0600);

    size_t off = 0;
    while (off < slen) {
        ssize_t w = write(fd, secret + off, slen - off);
        if (w < 0) {
            if (errno == EINTR) continue;
            close(fd);
            unlink(tmpl);
            bld_diag_set_error("secret_tmpfile", BLD_ERR_IO, strerror(errno));
            return BLD_ERR_IO;
        }
        off += (size_t)w;
    }
    if (close(fd) != 0) {
        unlink(tmpl);
        return BLD_ERR_IO;
    }
    memcpy(path_out, tmpl, (size_t)tn + 1u);
    return BLD_OK;
}

void bld_secret_tmpfile_destroy(const char *path) {
    if (!path || !path[0]) {
        return;
    }
    struct stat st;
    if (lstat(path, &st) == 0 && S_ISREG(st.st_mode)) {
        int fd = open(path, O_WRONLY | O_NOFOLLOW);
        if (fd >= 0) {
            unsigned char zeros[256];
            memset(zeros, 0, sizeof(zeros));
            off_t rem = st.st_size;
            while (rem > 0) {
                size_t chunk = (rem > (off_t)sizeof(zeros)) ? sizeof(zeros) : (size_t)rem;
                ssize_t w = write(fd, zeros, chunk);
                if (w <= 0) break;
                rem -= (off_t)w;
            }
            (void)fsync(fd);
            close(fd);
        }
    }
    (void)unlink(path);
}

/* ============================================================================
 * Zero-Shell posix_spawn Runner (stdin pipe for secrets, timeout/cancel)
 * ========================================================================== */

static void diag_log_sanitized_argv(const char *const *argv, size_t argc, int has_stdin_secret) {
    char line[1024];
    size_t off = 0;
    int n = snprintf(line, sizeof(line), "exec:");
    if (n > 0) off = (size_t)n;
    for (size_t i = 0; i < argc && off + 4u < sizeof(line); i++) {
        const char *arg = argv[i] ? argv[i] : "";
        /* Redact path after -password or -p if secret tmpfile */
        if (i > 0 && argv[i - 1] &&
            (strcmp(argv[i - 1], "-password") == 0 ||
             strcmp(argv[i - 1], "-password-value") == 0)) {
            arg = "<redacted>";
        }
        int k = snprintf(line + off, sizeof(line) - off, " %s", arg);
        if (k < 0) break;
        if ((size_t)k >= sizeof(line) - off) {
            off = sizeof(line) - 1u;
            break;
        }
        off += (size_t)k;
    }
    if (has_stdin_secret && off + 20u < sizeof(line)) {
        snprintf(line + off, sizeof(line) - off, " <stdin:redacted>");
    }
    bld_diag_append(line);
}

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
) {
    if (stdout_buf && stdout_cap > 0) stdout_buf[0] = '\0';
    if (stderr_buf && stderr_cap > 0) stderr_buf[0] = '\0';
    if (stdout_len_out) *stdout_len_out = 0;
    if (stderr_len_out) *stderr_len_out = 0;

    bld_exec_result res;
    memset(&res, 0, sizeof(res));
    res.exit_code = -1;

    if (!argv || argc == 0 || !argv[0] || !argv[0][0]) {
        res.rc = BLD_ERR_INVALID_ARG;
        if (result_out) *result_out = res;
        return res.rc;
    }

    char **cargv = (char **)calloc(argc + 1u, sizeof(char *));
    if (!cargv) {
        res.rc = BLD_ERR_NOMEM;
        if (result_out) *result_out = res;
        return res.rc;
    }
    for (size_t i = 0; i < argc; i++) {
        cargv[i] = (char *)(uintptr_t)argv[i];
    }
    cargv[argc] = NULL;

    diag_log_sanitized_argv(argv, argc, (stdin_data && stdin_len > 0) ? 1 : 0);

    int in_pipe[2]  = { -1, -1 };
    int out_pipe[2] = { -1, -1 };
    int err_pipe[2] = { -1, -1 };
    int devnull_fd  = -1;

    if (pipe(out_pipe) != 0 || pipe(err_pipe) != 0) {
        close_fd(&out_pipe[0]); close_fd(&out_pipe[1]);
        close_fd(&err_pipe[0]); close_fd(&err_pipe[1]);
        free(cargv);
        res.rc = BLD_ERR_IO;
        if (result_out) *result_out = res;
        return res.rc;
    }
    set_cloexec(out_pipe[0]); set_cloexec(out_pipe[1]);
    set_cloexec(err_pipe[0]); set_cloexec(err_pipe[1]);

    if (stdin_data && stdin_len > 0) {
        if (pipe(in_pipe) != 0) {
            close_fd(&out_pipe[0]); close_fd(&out_pipe[1]);
            close_fd(&err_pipe[0]); close_fd(&err_pipe[1]);
            free(cargv);
            res.rc = BLD_ERR_IO;
            if (result_out) *result_out = res;
            return res.rc;
        }
        set_cloexec(in_pipe[0]); set_cloexec(in_pipe[1]);
    } else {
        devnull_fd = open("/dev/null", O_RDONLY);
        if (devnull_fd >= 0) set_cloexec(devnull_fd);
    }

    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    if (in_pipe[0] >= 0) {
        posix_spawn_file_actions_adddup2(&fa, in_pipe[0], STDIN_FILENO);
    } else if (devnull_fd >= 0) {
        posix_spawn_file_actions_adddup2(&fa, devnull_fd, STDIN_FILENO);
    }
    posix_spawn_file_actions_adddup2(&fa, out_pipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&fa, err_pipe[1], STDERR_FILENO);

    uint64_t t_start = monotonic_ms();
    pid_t pid = -1;
    int sp = posix_spawn(&pid, argv[0], &fa, NULL, cargv, environ);
    posix_spawn_file_actions_destroy(&fa);
    free(cargv);

    close_fd(&in_pipe[0]);
    close_fd(&devnull_fd);
    close_fd(&out_pipe[1]);
    close_fd(&err_pipe[1]);

    if (sp != 0) {
        close_fd(&in_pipe[1]);
        close_fd(&out_pipe[0]);
        close_fd(&err_pipe[0]);
        res.rc = (sp == ENOENT) ? BLD_ERR_MISSING_TOOL : BLD_ERR_EXEC;
        bld_diag_set_error("posix_spawn", res.rc, strerror(sp));
        if (result_out) *result_out = res;
        return res.rc;
    }

    if (in_pipe[1] >= 0) set_nonblock(in_pipe[1]);
    set_nonblock(out_pipe[0]);
    set_nonblock(err_pipe[0]);

    size_t stdin_off = 0;
    size_t out_off = 0;
    size_t err_off = 0;
    int child_done = 0;
    int status = 0;
    int sent_term = 0;
    uint64_t term_sent_ms = 0;
    char drain[4096];

    while (!child_done || out_pipe[0] >= 0 || err_pipe[0] >= 0) {
        uint64_t now = monotonic_ms();
        uint64_t elapsed = (now >= t_start) ? (now - t_start) : 0;

        if (!sent_term) {
            if (cancel_cb && cancel_cb(cancel_ctx) != 0) {
                res.cancelled = 1;
                sent_term = 1;
                term_sent_ms = now;
                (void)kill(pid, SIGTERM);
                close_fd(&in_pipe[1]);
            } else if (timeout_ms > 0 && elapsed >= timeout_ms) {
                res.timed_out = 1;
                sent_term = 1;
                term_sent_ms = now;
                (void)kill(pid, SIGTERM);
                close_fd(&in_pipe[1]);
            }
        } else if (!child_done && now >= term_sent_ms && (now - term_sent_ms) >= 500u) {
            (void)kill(pid, SIGKILL);
        }

        struct pollfd pfds[3];
        nfds_t nfds = 0;
        int idx_in = -1, idx_out = -1, idx_err = -1;

        if (in_pipe[1] >= 0) {
            idx_in = (int)nfds;
            pfds[nfds].fd = in_pipe[1];
            pfds[nfds].events = POLLOUT;
            pfds[nfds].revents = 0;
            nfds++;
        }
        if (out_pipe[0] >= 0) {
            idx_out = (int)nfds;
            pfds[nfds].fd = out_pipe[0];
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }
        if (err_pipe[0] >= 0) {
            idx_err = (int)nfds;
            pfds[nfds].fd = err_pipe[0];
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }

        if (nfds > 0) {
            int pr = poll(pfds, nfds, 50);
            if (pr > 0) {
                if (idx_in >= 0 && (pfds[idx_in].revents & (POLLOUT | POLLERR | POLLHUP))) {
                    if (pfds[idx_in].revents & (POLLERR | POLLHUP)) {
                        close_fd(&in_pipe[1]);
                    } else if (stdin_off < stdin_len) {
                        ssize_t w = write(in_pipe[1], stdin_data + stdin_off, stdin_len - stdin_off);
                        if (w > 0) {
                            stdin_off += (size_t)w;
                            if (stdin_off >= stdin_len) {
                                close_fd(&in_pipe[1]);
                            }
                        } else if (w < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
                            close_fd(&in_pipe[1]);
                        }
                    } else {
                        close_fd(&in_pipe[1]);
                    }
                }
                if (idx_out >= 0 && (pfds[idx_out].revents & (POLLIN | POLLERR | POLLHUP))) {
                    for (;;) {
                        ssize_t r = read(out_pipe[0], drain, sizeof(drain));
                        if (r > 0) {
                            if (stdout_buf && stdout_cap > 1u && out_off < stdout_cap - 1u) {
                                size_t copy = (size_t)r;
                                size_t avail = (stdout_cap - 1u) - out_off;
                                if (copy > avail) copy = avail;
                                memcpy(stdout_buf + out_off, drain, copy);
                                out_off += copy;
                                stdout_buf[out_off] = '\0';
                            }
                        } else if (r == 0) {
                            close_fd(&out_pipe[0]);
                            break;
                        } else {
                            if (errno == EAGAIN || errno == EWOULDBLOCK) break;
                            if (errno == EINTR) continue;
                            close_fd(&out_pipe[0]);
                            break;
                        }
                    }
                }
                if (idx_err >= 0 && (pfds[idx_err].revents & (POLLIN | POLLERR | POLLHUP))) {
                    for (;;) {
                        ssize_t r = read(err_pipe[0], drain, sizeof(drain));
                        if (r > 0) {
                            if (stderr_buf && stderr_cap > 1u && err_off < stderr_cap - 1u) {
                                size_t copy = (size_t)r;
                                size_t avail = (stderr_cap - 1u) - err_off;
                                if (copy > avail) copy = avail;
                                memcpy(stderr_buf + err_off, drain, copy);
                                err_off += copy;
                                stderr_buf[err_off] = '\0';
                            }
                        } else if (r == 0) {
                            close_fd(&err_pipe[0]);
                            break;
                        } else {
                            if (errno == EAGAIN || errno == EWOULDBLOCK) break;
                            if (errno == EINTR) continue;
                            close_fd(&err_pipe[0]);
                            break;
                        }
                    }
                }
            }
        } else if (!child_done) {
            struct timespec nap = { 0, 10000000L }; /* 10ms */
            nanosleep(&nap, NULL);
        }

        if (!child_done) {
            pid_t wr = waitpid(pid, &status, WNOHANG);
            if (wr == pid) {
                child_done = 1;
                close_fd(&in_pipe[1]);
            } else if (wr < 0 && errno != EINTR) {
                child_done = 1;
                close_fd(&in_pipe[1]);
            }
        }
    }

    if (stdout_len_out) *stdout_len_out = out_off;
    if (stderr_len_out) *stderr_len_out = err_off;

    uint64_t t_end = monotonic_ms();
    res.duration_ms = (t_end >= t_start) ? (t_end - t_start) : 0;

    if (WIFEXITED(status)) {
        res.exit_code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
        res.term_signal = WTERMSIG(status);
    }

    if (res.cancelled) {
        res.rc = BLD_ERR_CANCELLED;
    } else if (res.timed_out) {
        res.rc = BLD_ERR_TIMEOUT;
    } else if (res.exit_code == 0) {
        res.rc = BLD_OK;
    } else {
        res.rc = BLD_ERR_EXEC;
    }

    if (result_out) *result_out = res;
    return res.rc;
}

/* ============================================================================
 * Runtime Tool Probe (Finder-safe: checks Homebrew/system dirs + PATH)
 * ========================================================================== */

static const char *const k_tool_names[BLD_TOOL_COUNT] = {
    "7zz", "7z", "zstd", "brotli", "lz4", "xz", "unrar", "lzip"
};

#if defined(__APPLE__) || defined(__MACH__)
static const char *const k_search_dirs[] = {
    "/opt/homebrew/bin",
    "/usr/local/bin",
    "/usr/bin",
    "/bin",
    NULL
};
#elif defined(_WIN32) || defined(_WIN64)
static const char *const k_search_dirs[] = {
    NULL
};
#else /* Linux and other POSIX */
static const char *const k_search_dirs[] = {
    "/usr/local/bin",
    "/usr/bin",
    "/bin",
    NULL
};
#endif

static int is_executable_file(const char *path) {
    struct stat st;
    if (!path || stat(path, &st) != 0) {
        return 0;
    }
    if (!S_ISREG(st.st_mode)) {
        return 0;
    }
    return (access(path, X_OK) == 0) ? 1 : 0;
}

int32_t bld_tool_find_path(int32_t tool_id, char *path_out, size_t path_cap) {
    if (tool_id < 0 || tool_id >= BLD_TOOL_COUNT || !path_out || path_cap < 2u) {
        return BLD_ERR_INVALID_ARG;
    }
    path_out[0] = '\0';
    const char *name = k_tool_names[tool_id];

    /* Check well-known locations first (GUI apps launched from Finder miss Homebrew PATH). */
    for (int i = 0; k_search_dirs[i] != NULL; i++) {
        char candidate[BLD_TOOL_PATH_MAX];
        int n = snprintf(candidate, sizeof(candidate), "%s/%s", k_search_dirs[i], name);
        if (n > 0 && (size_t)n < sizeof(candidate) && is_executable_file(candidate)) {
            if ((size_t)n >= path_cap) return BLD_ERR_INVALID_ARG;
            memcpy(path_out, candidate, (size_t)n + 1u);
            return BLD_OK;
        }
    }

    /* Fall back to PATH. */
    const char *env_path = getenv("PATH");
    if (env_path && env_path[0]) {
        const char *p = env_path;
        while (*p) {
            const char *colon = strchr(p, ':');
            size_t dlen = colon ? (size_t)(colon - p) : strlen(p);
            if (dlen > 0 && dlen < BLD_TOOL_PATH_MAX - 64u) {
                char candidate[BLD_TOOL_PATH_MAX];
                int n = snprintf(candidate, sizeof(candidate), "%.*s/%s", (int)dlen, p, name);
                if (n > 0 && (size_t)n < sizeof(candidate) && is_executable_file(candidate)) {
                    if ((size_t)n >= path_cap) return BLD_ERR_INVALID_ARG;
                    memcpy(path_out, candidate, (size_t)n + 1u);
                    return BLD_OK;
                }
            }
            if (!colon) break;
            p = colon + 1;
        }
    }

    return BLD_ERR_NOT_FOUND;
}

static void trim_first_line(const char *src, char *dst, size_t dst_cap) {
    if (!dst || dst_cap == 0) return;
    dst[0] = '\0';
    if (!src) return;
    while (*src == ' ' || *src == '\t' || *src == '\r' || *src == '\n') src++;
    size_t i = 0;
    while (src[i] && src[i] != '\n' && src[i] != '\r' && i + 1u < dst_cap) {
        dst[i] = src[i];
        i++;
    }
    while (i > 0 && (dst[i - 1] == ' ' || dst[i - 1] == '\t')) i--;
    dst[i] = '\0';
}

int32_t bld_tool_probe_one(int32_t tool_id, bld_tool_info *out) {
    if (tool_id < 0 || tool_id >= BLD_TOOL_COUNT || !out) {
        return BLD_ERR_INVALID_ARG;
    }
    memset(out, 0, sizeof(*out));
    out->tool_id = tool_id;
    snprintf(out->name, sizeof(out->name), "%s", k_tool_names[tool_id]);

    if (bld_tool_find_path(tool_id, out->path, sizeof(out->path)) != BLD_OK) {
        out->found = 0;
        return BLD_OK;
    }
    out->found = 1;

    const char *ver_flag = "--version";
    if (tool_id == BLD_TOOL_7ZZ || tool_id == BLD_TOOL_7Z || tool_id == BLD_TOOL_UNRAR) {
        ver_flag = NULL; /* 7zz/7z/unrar print banner when run with no args or -version */
    }
    const char *argv_two[2] = { out->path, ver_flag };
    const char *argv_one[1] = { out->path };
    char obuf[512];
    char ebuf[256];
    bld_exec_result eres;

    (void)bld_exec_argv(
        ver_flag ? argv_two : argv_one,
        ver_flag ? 2u : 1u,
        NULL, 0,
        obuf, sizeof(obuf), NULL,
        ebuf, sizeof(ebuf), NULL,
        2000u, NULL, NULL, &eres
    );

    if (obuf[0]) {
        trim_first_line(obuf, out->version, sizeof(out->version));
    } else if (ebuf[0]) {
        trim_first_line(ebuf, out->version, sizeof(out->version));
    }
    return BLD_OK;
}

int32_t bld_tool_probe_all(bld_tool_info *out_array, size_t max_count) {
    if (!out_array || max_count == 0) {
        return BLD_ERR_INVALID_ARG;
    }
    size_t count = (max_count < (size_t)BLD_TOOL_COUNT) ? max_count : (size_t)BLD_TOOL_COUNT;
    for (size_t i = 0; i < count; i++) {
        (void)bld_tool_probe_one((int32_t)i, &out_array[i]);
    }
    return (int32_t)count;
}

/* ============================================================================
 * Path Safety (Zip Slip / Traversal / Symlink Escape) & macOS Metadata Filter
 * ========================================================================== */

static int is_ascii_alpha(unsigned char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

int32_t bld_path_is_safe_extract(const char *raw_path, size_t raw_len) {
    if (!raw_path || raw_len == 0) {
        return 0;
    }
    /* Reject embedded NUL bytes. */
    if (memchr(raw_path, '\0', raw_len) != NULL) {
        return 0;
    }
    /* Reject leading slash / backslash / Windows drive prefix. */
    if (raw_path[0] == '/' || raw_path[0] == '\\') {
        return 0;
    }
    if (raw_len >= 2u && is_ascii_alpha((unsigned char)raw_path[0]) && raw_path[1] == ':') {
        return 0;
    }
    /* Reject ASCII control characters. */
    for (size_t i = 0; i < raw_len; i++) {
        unsigned char c = (unsigned char)raw_path[i];
        if (c < 0x20u || c == 0x7fu) {
            return 0;
        }
    }
    /* Check every path segment split on '/' or '\\' for ".." traversal. */
    size_t seg_start = 0;
    for (size_t i = 0; i <= raw_len; i++) {
        if (i == raw_len || raw_path[i] == '/' || raw_path[i] == '\\') {
            size_t seg_len = i - seg_start;
            if (seg_len == 2u && raw_path[seg_start] == '.' && raw_path[seg_start + 1u] == '.') {
                return 0;
            }
            seg_start = i + 1u;
        }
    }
    return 1;
}

static int path_depth_of_parent(const char *entry_path) {
    if (!entry_path || !entry_path[0]) return 0;
    size_t len = strlen(entry_path);
    /* Trim trailing slashes. */
    while (len > 0 && entry_path[len - 1] == '/') len--;
    int depth = 0;
    size_t seg_start = 0;
    for (size_t i = 0; i <= len; i++) {
        if (i == len || entry_path[i] == '/') {
            size_t slen = i - seg_start;
            if (i < len) { /* only count parent directory segments */
                if (slen == 0 || (slen == 1u && entry_path[seg_start] == '.')) {
                    /* ignore */
                } else if (slen == 2u && entry_path[seg_start] == '.' && entry_path[seg_start + 1u] == '.') {
                    return -1;
                } else {
                    depth++;
                }
            }
            seg_start = i + 1u;
        }
    }
    return depth;
}

int32_t bld_symlink_target_is_safe(const char *entry_path, const char *link_target) {
    if (!entry_path || !link_target || !link_target[0]) {
        return 0;
    }
    size_t tlen = strlen(link_target);
    if (link_target[0] == '/' || link_target[0] == '\\') {
        return 0;
    }
    if (tlen >= 2u && is_ascii_alpha((unsigned char)link_target[0]) && link_target[1] == ':') {
        return 0;
    }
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
            if (slen == 0 || (slen == 1u && link_target[seg_start] == '.')) {
                /* no change */
            } else if (slen == 2u && link_target[seg_start] == '.' && link_target[seg_start + 1u] == '.') {
                depth--;
                if (depth < 0) {
                    return 0; /* escapes archive root */
                }
            } else {
                depth++;
            }
            seg_start = i + 1u;
        }
    }
    return 1;
}

int32_t bld_is_mac_metadata_path(const char *path) {
    if (!path || !path[0]) {
        return 0;
    }
    size_t len = strlen(path);
    while (len > 0 && (path[len - 1] == '/' || path[len - 1] == '\\')) {
        len--;
    }
    if (len == 0) {
        return 0;
    }
    size_t seg_start = 0;
    for (size_t i = 0; i <= len; i++) {
        if (i == len || path[i] == '/' || path[i] == '\\') {
            size_t slen = i - seg_start;
            const char *seg = path + seg_start;
            if (slen == 8u && memcmp(seg, "__MACOSX", 8u) == 0) {
                return 1;
            }
            if (i == len) {
                if (slen == 9u && memcmp(seg, ".DS_Store", 9u) == 0) {
                    return 1;
                }
                if (slen >= 2u && seg[0] == '.' && seg[1] == '_') {
                    return 1;
                }
            }
            seg_start = i + 1u;
        }
    }
    return 0;
}

/* ============================================================================
 * Safe Byte-Split & Rejoin Writer (256 KB streaming buffers)
 * ========================================================================== */

static void cleanup_split_parts(const char *out_prefix, uint32_t parts_created) {
    char ppath[PATH_MAX];
    for (uint32_t i = 1u; i <= parts_created; i++) {
        snprintf(ppath, sizeof(ppath), "%s.%03u", out_prefix, i);
        (void)unlink(ppath);
    }
}

int32_t bld_split_file(
    const char      *src_path,
    uint64_t         part_size,
    const char      *out_prefix,
    uint32_t        *parts_written_out,
    bld_progress_fn  progress_cb,
    void            *progress_ctx
) {
    if (parts_written_out) *parts_written_out = 0;
    if (!src_path || !src_path[0] || !out_prefix || !out_prefix[0] || part_size == 0) {
        return BLD_ERR_INVALID_ARG;
    }

    struct stat st;
    if (lstat(src_path, &st) != 0 || !S_ISREG(st.st_mode)) {
        bld_diag_set_error("split_file", BLD_ERR_IO, "source is not a regular file");
        return BLD_ERR_IO;
    }
    uint64_t total_bytes = (st.st_size > 0) ? (uint64_t)st.st_size : 0;

    int in_fd = open(src_path, O_RDONLY | O_NOFOLLOW);
    if (in_fd < 0) {
        bld_diag_set_error("split_file", BLD_ERR_IO, strerror(errno));
        return BLD_ERR_IO;
    }

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        close(in_fd);
        return BLD_ERR_NOMEM;
    }

    uint32_t part_idx = 0;
    uint64_t part_written = 0;
    uint64_t total_done = 0;
    int out_fd = -1;
    char part_path[PATH_MAX];
    int32_t rc = BLD_OK;

    for (;;) {
        if (progress_cb && progress_cb(progress_ctx, total_done, total_bytes, part_idx ? part_path : src_path) != 0) {
            rc = BLD_ERR_CANCELLED;
            break;
        }
        size_t to_read = BLD_STREAM_BUF_SIZE;
        if (out_fd >= 0) {
            uint64_t rem = part_size - part_written;
            if (rem < to_read) to_read = (size_t)rem;
        }
        ssize_t r = read(in_fd, buf, to_read);
        if (r < 0) {
            if (errno == EINTR) continue;
            bld_diag_set_error("split_file", BLD_ERR_IO, strerror(errno));
            rc = BLD_ERR_IO;
            break;
        }
        if (r == 0) {
            break;
        }

        size_t off = 0;
        while (off < (size_t)r) {
            if (out_fd < 0 || part_written >= part_size) {
                close_fd(&out_fd);
                part_idx++;
                int n = snprintf(part_path, sizeof(part_path), "%s.%03u", out_prefix, part_idx);
                if (n <= 0 || (size_t)n >= sizeof(part_path)) {
                    rc = BLD_ERR_INVALID_ARG;
                    break;
                }
                out_fd = open(part_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
                if (out_fd < 0) {
                    bld_diag_set_error("split_file", BLD_ERR_IO, strerror(errno));
                    rc = BLD_ERR_IO;
                    break;
                }
                part_written = 0;
            }
            size_t avail = (size_t)r - off;
            uint64_t rem = part_size - part_written;
            if (avail > rem) avail = (size_t)rem;
            ssize_t w = write(out_fd, buf + off, avail);
            if (w < 0) {
                if (errno == EINTR) continue;
                bld_diag_set_error("split_file", BLD_ERR_IO, strerror(errno));
                rc = BLD_ERR_IO;
                break;
            }
            off += (size_t)w;
            part_written += (uint64_t)w;
            total_done += (uint64_t)w;
        }
        if (rc != BLD_OK) break;
    }

    /* Ensure zero-byte input still writes one .001 file if requested. */
    if (rc == BLD_OK && part_idx == 0) {
        part_idx = 1u;
        snprintf(part_path, sizeof(part_path), "%s.%03u", out_prefix, part_idx);
        out_fd = open(part_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
        if (out_fd < 0) {
            rc = BLD_ERR_IO;
        }
    }

    if (out_fd >= 0 && fsync(out_fd) != 0 && rc == BLD_OK) {
        rc = BLD_ERR_IO;
    }
    close_fd(&out_fd);
    close(in_fd);
    free(buf);

    if (rc != BLD_OK) {
        cleanup_split_parts(out_prefix, part_idx);
        return rc;
    }
    if (progress_cb) {
        (void)progress_cb(progress_ctx, total_done, total_bytes, part_path);
    }
    if (parts_written_out) *parts_written_out = part_idx;
    return BLD_OK;
}

int32_t bld_rejoin_files(
    const char      *first_part_path,
    const char      *dst_path,
    uint64_t        *bytes_written_out,
    bld_progress_fn  progress_cb,
    void            *progress_ctx
) {
    if (bytes_written_out) *bytes_written_out = 0;
    if (!first_part_path || !dst_path || !first_part_path[0] || !dst_path[0]) {
        return BLD_ERR_INVALID_ARG;
    }
    size_t flen = strlen(first_part_path);
    if (flen < 5u || strcmp(first_part_path + flen - 4u, ".001") != 0) {
        bld_diag_set_error("rejoin_files", BLD_ERR_INVALID_ARG, "first part must end with .001");
        return BLD_ERR_INVALID_ARG;
    }
    size_t prefix_len = flen - 4u;
    if (prefix_len >= PATH_MAX - 16u) {
        return BLD_ERR_INVALID_ARG;
    }
    char prefix[PATH_MAX];
    memcpy(prefix, first_part_path, prefix_len);
    prefix[prefix_len] = '\0';

    /* Sum total size across consecutive parts for progress reporting. */
    uint64_t total_bytes = 0;
    uint32_t part_count = 0;
    char part_path[PATH_MAX];
    for (uint32_t i = 1u; i <= 9999u; i++) {
        snprintf(part_path, sizeof(part_path), "%s.%03u", prefix, i);
        struct stat st;
        if (lstat(part_path, &st) != 0 || !S_ISREG(st.st_mode)) {
            break;
        }
        total_bytes += (st.st_size > 0) ? (uint64_t)st.st_size : 0;
        part_count = i;
    }
    if (part_count == 0) {
        bld_diag_set_error("rejoin_files", BLD_ERR_NOT_FOUND, first_part_path);
        return BLD_ERR_NOT_FOUND;
    }

    int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (out_fd < 0) {
        bld_diag_set_error("rejoin_files", BLD_ERR_IO, strerror(errno));
        return BLD_ERR_IO;
    }

    uint8_t *buf = (uint8_t *)malloc(BLD_STREAM_BUF_SIZE);
    if (!buf) {
        close(out_fd);
        (void)unlink(dst_path);
        return BLD_ERR_NOMEM;
    }

    uint64_t done = 0;
    int32_t rc = BLD_OK;

    for (uint32_t i = 1u; i <= part_count && rc == BLD_OK; i++) {
        snprintf(part_path, sizeof(part_path), "%s.%03u", prefix, i);
        int in_fd = open(part_path, O_RDONLY | O_NOFOLLOW);
        if (in_fd < 0) {
            bld_diag_set_error("rejoin_files", BLD_ERR_IO, strerror(errno));
            rc = BLD_ERR_IO;
            break;
        }
        for (;;) {
            if (progress_cb && progress_cb(progress_ctx, done, total_bytes, part_path) != 0) {
                rc = BLD_ERR_CANCELLED;
                break;
            }
            ssize_t r = read(in_fd, buf, BLD_STREAM_BUF_SIZE);
            if (r < 0) {
                if (errno == EINTR) continue;
                bld_diag_set_error("rejoin_files", BLD_ERR_IO, strerror(errno));
                rc = BLD_ERR_IO;
                break;
            }
            if (r == 0) break;
            size_t off = 0;
            while (off < (size_t)r) {
                ssize_t w = write(out_fd, buf + off, (size_t)r - off);
                if (w < 0) {
                    if (errno == EINTR) continue;
                    bld_diag_set_error("rejoin_files", BLD_ERR_IO, strerror(errno));
                    rc = BLD_ERR_IO;
                    break;
                }
                off += (size_t)w;
                done += (uint64_t)w;
            }
            if (rc != BLD_OK) break;
        }
        close(in_fd);
    }

    if (rc == BLD_OK && fsync(out_fd) != 0) {
        rc = BLD_ERR_IO;
    }
    close(out_fd);
    free(buf);

    if (rc != BLD_OK) {
        (void)unlink(dst_path);
        return rc;
    }
    if (progress_cb) {
        (void)progress_cb(progress_ctx, done, total_bytes, dst_path);
    }
    if (bytes_written_out) *bytes_written_out = done;
    return BLD_OK;
}

/* ============================================================================
 * lstat Identity Check + /usr/bin/trash Move-to-Trash
 * ========================================================================== */

int32_t bld_file_lstat_identity(const char *path, bld_file_identity *out) {
    if (!path || !path[0] || !out) {
        return BLD_ERR_INVALID_ARG;
    }
    memset(out, 0, sizeof(*out));
    struct stat st;
    if (lstat(path, &st) != 0) {
        bld_diag_set_error("lstat", BLD_ERR_NOT_FOUND, strerror(errno));
        return BLD_ERR_NOT_FOUND;
    }
    out->dev        = (uint64_t)st.st_dev;
    out->ino        = (uint64_t)st.st_ino;
    out->size       = (int64_t)st.st_size;
#if defined(__APPLE__) || defined(__MACH__)
    out->mtime_sec  = (int64_t)st.st_mtimespec.tv_sec;
    out->mtime_nsec = (int64_t)st.st_mtimespec.tv_nsec;
#else
    out->mtime_sec  = (int64_t)st.st_mtim.tv_sec;
    out->mtime_nsec = (int64_t)st.st_mtim.tv_nsec;
#endif
    out->mode       = (uint32_t)st.st_mode;
    out->valid      = 1u;
    return BLD_OK;
}

int32_t bld_trash_if_unchanged(const char *path, const bld_file_identity *expected) {
    if (!path || !path[0] || !expected || !expected->valid) {
        return BLD_ERR_INVALID_ARG;
    }
    bld_file_identity cur;
    int32_t rc = bld_file_lstat_identity(path, &cur);
    if (rc != BLD_OK) {
        return rc;
    }
    if (cur.dev != expected->dev ||
        cur.ino != expected->ino ||
        cur.size != expected->size ||
        cur.mtime_sec != expected->mtime_sec ||
        cur.mtime_nsec != expected->mtime_nsec ||
        cur.mode != expected->mode) {
        bld_diag_set_error("trash", BLD_ERR_IDENTITY_CHANGED, "file changed after archiving; refusing to trash");
        return BLD_ERR_IDENTITY_CHANGED;
    }

    /* Resolve a platform trash helper. macOS ships /usr/bin/trash; Linux uses
     * gio (GNOME) or trash-cli when installed. */
    const char *trash_bin = NULL;
    static const char *const mac_trash[] = { "/usr/bin/trash", NULL };
#if defined(__APPLE__) || defined(__MACH__)
    for (int i = 0; mac_trash[i]; i++) {
        if (access(mac_trash[i], X_OK) == 0) { trash_bin = mac_trash[i]; break; }
    }
#elif defined(_WIN32) || defined(_WIN64)
    trash_bin = NULL; /* no shell trash on Windows; caller should delete() instead */
#else /* Linux and other POSIX */
    {
        const char *names[] = { "gio", "trash", "trash-put", NULL };
        const char *env_path = getenv("PATH");
        for (int i = 0; names[i] && !trash_bin; i++) {
            const char *p = env_path;
            while (p && *p) {
                const char *colon = strchr(p, ':');
                size_t dlen = colon ? (size_t)(colon - p) : strlen(p);
                char cand[BLD_TOOL_PATH_MAX];
                if (dlen > 0 && dlen < sizeof(cand) - 64u) {
                    snprintf(cand, sizeof(cand), "%.*s/%s", (int)dlen, p, names[i]);
                    if (access(cand, X_OK) == 0) { trash_bin = cand; break; }
                }
                if (!colon) break;
                p = colon + 1;
            }
        }
    }
#endif
    if (!trash_bin) {
        bld_diag_set_error("trash", BLD_ERR_MISSING_TOOL, "no trash helper found (install gio/trash-cli)");
        return BLD_ERR_MISSING_TOOL;
    }

    /* Prefix relative `-foo` with `./` to avoid flag parsing and preserve symlinks. */
    char safe_path[PATH_MAX];
    const char *trash_arg = path;
    if (path[0] == '-') {
        int n = snprintf(safe_path, sizeof(safe_path), "./%s", path);
        if (n <= 0 || (size_t)n >= sizeof(safe_path)) {
            return BLD_ERR_INVALID_ARG;
        }
        trash_arg = safe_path;
    }

#if defined(__APPLE__) || defined(__MACH__)
    const char *argv[3] = { trash_bin, "-s", trash_arg };
    size_t argc = 3u;
#else
    /* gio trash / trash-put take the path directly (no -s flag). */
    const char *argv[2] = { trash_bin, trash_arg };
    if (strstr(trash_bin, "gio")) {
        /* gio needs a subcommand */
        const char *argv3[3] = { trash_bin, "trash", trash_arg };
        char ebuf[512];
        bld_exec_result eres;
        rc = bld_exec_argv(argv3, 3u, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 15000u, NULL, NULL, &eres);
        if (rc != BLD_OK) {
            bld_diag_set_error("trash", rc, ebuf[0] ? ebuf : "trash command failed");
            return rc;
        }
        secure_zero(&cur, sizeof(cur));
        return BLD_OK;
    }
    size_t argc = 2u;
#endif
    char ebuf[512];
    bld_exec_result eres;
    rc = bld_exec_argv((const char *const *)argv, argc, NULL, 0, NULL, 0, NULL, ebuf, sizeof(ebuf), NULL, 15000u, NULL, NULL, &eres);
    if (rc != BLD_OK) {
        bld_diag_set_error("trash", rc, ebuf[0] ? ebuf : "trash command failed");
        return rc;
    }
    secure_zero(&cur, sizeof(cur));
    return BLD_OK;
}
