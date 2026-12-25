#ifndef BLD_SHIM_GUI_H
#define BLD_SHIM_GUI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BLD_GUI_ABI_VERSION 1u

/* Initial view mode constants */
#define BLD_GUI_MODE_AUTO     (-1)
#define BLD_GUI_MODE_COMPRESS   0
#define BLD_GUI_MODE_BROWSE     1

/* Tool availability bitmask (mirrors enum bld_tool_id in native/bld_shim.h) */
#define BLD_TOOL_MASK_7ZZ    (1u << 0)
#define BLD_TOOL_MASK_7Z     (1u << 1)
#define BLD_TOOL_MASK_ZSTD   (1u << 2)
#define BLD_TOOL_MASK_BROTLI (1u << 3)
#define BLD_TOOL_MASK_LZ4    (1u << 4)
#define BLD_TOOL_MASK_XZ     (1u << 5)
#define BLD_TOOL_MASK_UNRAR  (1u << 6)
#define BLD_TOOL_MASK_LZIP   (1u << 7)

/* Launch configuration passed from src/gui.blood into the AppKit/Metal shell */
typedef struct bld_gui_config {
    const char *open_path;        /* Optional archive or file to open/stage on launch */
    const char *stage_path;       /* Optional file/folder to stage into Compress drop vessel */
    const char *screenshot_path;  /* Optional --smoke-screenshot PNG output path */
    const char *shader_path;      /* Optional override path to bld_shaders.metal */
    int32_t     initial_mode;     /* BLD_GUI_MODE_AUTO / COMPRESS / BROWSE */
    int32_t     initial_log_open; /* 1 to open Diagnostics drawer on launch */
    int32_t     initial_map_mode; /* 1 to start Browse view in squarified Map treemap mode */
    int32_t     preview_progress_milli; /* -1 = unset; 0..1000 previews liquid crimson bar */
    int32_t     smoke_delay_ms;   /* Delay before capturing screenshot (default 650ms) */
    int32_t     smoke_quit;       /* 1 to terminate cleanly after screenshot */
    uint32_t    tool_mask;        /* Optional pre-probed tool bitmask (0 = probe inside) */
} bld_gui_config;

/*
 * Optional Blood-side callbacks (called strictly on the AppKit main thread).
 * Declared weak in native/shim_gui.m so shim_gui.m also compiles standalone;
 * implemented via @c_fn in src/gui.blood to connect bld.core directly.
 */
extern int32_t bld_gui_core_detect_format(const char *path, size_t path_len);
extern int32_t bld_gui_core_parse_split_size(
    const char *text,
    size_t      text_len,
    uint64_t   *bytes_out,
    char       *err_out,
    size_t      err_cap
);
extern int32_t bld_gui_core_format_bytes(uint64_t bytes, char *out, size_t out_cap);
extern int32_t bld_gui_core_decide_trash(
    int32_t exit_code,
    int32_t all_parts_closed,
    int32_t verify_requested,
    int32_t verify_passed
);
extern int32_t bld_gui_core_level_label(
    int32_t format_id,
    int32_t stop,
    char   *label_out,
    size_t  label_cap
);

/* Run the hybrid AppKit + Metal GUI event loop (blocks until app quits). */
int32_t bld_gui_run(const bld_gui_config *cfg);

/* Flat wrapper matching Blood FFI scalar/CStr marshaling cleanly (legacy ABI). */
int32_t bld_gui_launch(
    const char *open_path,
    const char *screenshot_path,
    const char *shader_path,
    int32_t     initial_mode,
    int32_t     initial_log_open,
    int32_t     smoke_delay_ms,
    int32_t     smoke_quit
);

/* Extended wrapper supporting --stage, --map, and --progress preview flags. */
int32_t bld_gui_launch_ex(
    const char *open_path,
    const char *stage_path,
    const char *screenshot_path,
    const char *shader_path,
    int32_t     initial_mode,
    int32_t     initial_log_open,
    int32_t     initial_map_mode,
    int32_t     preview_progress_milli,
    int32_t     smoke_delay_ms,
    int32_t     smoke_quit
);

/* Probe optional CLI tools and return bitmask (BLD_TOOL_MASK_*). */
uint32_t bld_gui_probe_tool_mask(void);

/* Check GUI shim ABI version. */
uint32_t bld_gui_abi_version(void);

#ifdef __cplusplus
}
#endif

#endif /* BLD_SHIM_GUI_H */
