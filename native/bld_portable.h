#ifndef BLD_PORTABLE_H
#define BLD_PORTABLE_H

/*
 * Cross-platform feature detection for the bld C shims.
 *
 * Supported shim targets:
 *   - macOS (Apple): full libarchive + libcompression + AppKit GUI
 *   - Linux (glibc/musl): libarchive + external CLI delegates
 *   - Windows (MSVC/MinGW): stubbed where POSIX primitives are unavailable
 *
 * The Blood package.blood `ffi.linux` / `ffi.windows` Link blocks select
 * which C sources and libraries are compiled per target.
 */

#if defined(_WIN32) || defined(_WIN64)
    #define BLD_OS_WINDOWS 1
    #define BLD_OS_POSIX   0
    #ifndef WIN32_LEAN_AND_MEAN
        #define WIN32_LEAN_AND_MEAN
    #endif
    #include <windows.h>
#elif defined(__APPLE__) || defined(__MACH__)
    #define BLD_OS_MACOS  1
    #define BLD_OS_POSIX  1
#elif defined(__linux__) || defined(__linux) || defined(linux)
    #define BLD_OS_LINUX  1
    #define BLD_OS_POSIX  1
#else
    /* Unknown POSIX-ish platform: assume POSIX, no OS-specific features. */
    #define BLD_OS_POSIX  1
#endif

#if BLD_OS_POSIX
    #include <unistd.h>
    #include <spawn.h>
    #include <sys/wait.h>
    #include <poll.h>
    #include <pthread.h>
#endif

/* Null-device path used when redirecting a child's stdin. */
#if BLD_OS_WINDOWS
    #define BLD_DEV_NULL "NUL"
#else
    #define BLD_DEV_NULL "/dev/null"
#endif

/* External macOS-only archive backends (aa/aea/diskutil/hdiutil/trash). */
#if BLD_OS_MACOS
    #define BLD_HAVE_MAC_BACKENDS 1
#else
    #define BLD_HAVE_MAC_BACKENDS 0
#endif

/* Apple libcompression framework (lz4/br/lzfse/lzma raw streams). */
#if BLD_OS_MACOS
    #define BLD_HAVE_LIBCOMPRESSION 1
#else
    #define BLD_HAVE_LIBCOMPRESSION 0
#endif

/* libarchive availability: all POSIX targets link -larchive. */
#if BLD_OS_POSIX
    #define BLD_HAVE_LIBARCHIVE 1
#else
    #define BLD_HAVE_LIBARCHIVE 0
#endif

#endif /* BLD_PORTABLE_H */
