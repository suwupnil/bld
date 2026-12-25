#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>

#include <mach-o/dyld.h>
#include <math.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "bld_shim.h"
#include "shim_gui.h"

/* ============================================================================
 * Weak Blood-side callback declarations (overridden by @c_fn in src/gui.blood)
 * ========================================================================== */

__attribute__((weak)) extern int32_t bld_gui_core_detect_format(const char *path, size_t path_len);
__attribute__((weak)) extern int32_t bld_gui_core_parse_split_size(
    const char *text, size_t text_len, uint64_t *bytes_out, char *err_out, size_t err_cap
);
__attribute__((weak)) extern int32_t bld_gui_core_format_bytes(uint64_t bytes, char *out, size_t out_cap);
__attribute__((weak)) extern int32_t bld_gui_core_decide_trash(
    int32_t exit_code, int32_t all_parts_closed, int32_t verify_requested, int32_t verify_passed
);
__attribute__((weak)) extern int32_t bld_gui_core_level_label(
    int32_t format_id, int32_t stop, char *label_out, size_t label_cap
);

/* ============================================================================
 * Shader Uniform ABI (exact 48-byte match with native/bld_shaders.metal)
 * ========================================================================== */

typedef struct BldShaderUniforms {
    float    viewport_px[2];
    float    pointer_uv[2];
    float    time;
    float    progress;
    float    velocity;
    float    drag_amount;
    float    pulse_done;
    float    pulse_error;
    float    reduce_motion;
    uint32_t mode;
} BldShaderUniforms;

_Static_assert(sizeof(BldShaderUniforms) == 48, "BldShaderUniforms must be 48 bytes");
_Static_assert(offsetof(BldShaderUniforms, viewport_px) == 0, "viewport_px offset");
_Static_assert(offsetof(BldShaderUniforms, pointer_uv) == 8, "pointer_uv offset");
_Static_assert(offsetof(BldShaderUniforms, time) == 16, "time offset");
_Static_assert(offsetof(BldShaderUniforms, progress) == 20, "progress offset");
_Static_assert(offsetof(BldShaderUniforms, velocity) == 24, "velocity offset");
_Static_assert(offsetof(BldShaderUniforms, drag_amount) == 28, "drag_amount offset");
_Static_assert(offsetof(BldShaderUniforms, pulse_done) == 32, "pulse_done offset");
_Static_assert(offsetof(BldShaderUniforms, pulse_error) == 36, "pulse_error offset");
_Static_assert(offsetof(BldShaderUniforms, reduce_motion) == 40, "reduce_motion offset");
_Static_assert(offsetof(BldShaderUniforms, mode) == 44, "mode offset");

/* Exact 80-byte instanced tile layout matching native/bld_shaders.metal (#75) */
typedef struct BldTileInstance {
    float rect_px[4];       /* Offset  0: x, y, w, h in view pixels (top-left origin) */
    float view_and_time[4]; /* Offset 16: view_w, view_h, time_sec (0..8.0s), reduce_motion */
    float state[4];         /* Offset 32: fill_level [0..1], phase, hover [0..1], selected [0..1] */
    float pointer[4];       /* Offset 48: local_px_x, local_px_y, pointer_vel_x [-1..1], is_unsafe [0..1] */
    float style[4];         /* Offset 64: corner_radius_px (0->auto), headspace_tint, intensity (0->1.0), reserved */
} BldTileInstance;

_Static_assert(sizeof(BldTileInstance) == 80, "BldTileInstance must be 80 bytes");
_Static_assert(offsetof(BldTileInstance, rect_px) == 0, "rect_px offset");
_Static_assert(offsetof(BldTileInstance, view_and_time) == 16, "view_and_time offset");
_Static_assert(offsetof(BldTileInstance, state) == 32, "state offset");
_Static_assert(offsetof(BldTileInstance, pointer) == 48, "pointer offset");
_Static_assert(offsetof(BldTileInstance, style) == 64, "style offset");

/* ============================================================================
 * Design Tokens — Stepped Warm Obsidian + Luminous Crimson (82 / 15 / 3)
 * ========================================================================== */

static inline NSColor *bld_color_hex(uint32_t rgb, CGFloat alpha) {
    CGFloat r = ((rgb >> 16) & 0xFF) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xFF) / 255.0;
    CGFloat b = (rgb & 0xFF) / 255.0;
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:alpha];
}

#define COL_BG_CANVAS       bld_color_hex(0x090708, 1.0)
#define COL_BG_TILE         bld_color_hex(0x120e10, 0.88)
#define COL_BG_TILE_DEEP    bld_color_hex(0x0d090b, 0.94)
#define COL_BG_LOG          bld_color_hex(0x0b090a, 0.96)
#define COL_BG_ELEVATED     bld_color_hex(0x1c1518, 0.94)
#define COL_BG_HOVER        bld_color_hex(0x281e22, 0.98)
#define COL_BG_ACTIVE_PILL  bld_color_hex(0x513339, 0.96)

#define COL_SPEC_TOP        [NSColor colorWithSRGBRed:1.0 green:0.922 blue:0.902 alpha:0.085]
#define COL_SPEC_STRONG     [NSColor colorWithSRGBRed:1.0 green:0.900 blue:0.890 alpha:0.20]
#define COL_HAIRLINE        [NSColor colorWithSRGBRed:1.0 green:0.922 blue:0.902 alpha:0.06]
#define COL_HAIRLINE_STRONG [NSColor colorWithSRGBRed:1.0 green:0.922 blue:0.902 alpha:0.12]
#define COL_FOCUS_RIM       bld_color_hex(0xff6b78, 0.85)

#define COL_ACCENT_TOP      bld_color_hex(0xe21e38, 1.0)
#define COL_ACCENT_BOT      bld_color_hex(0x990c1f, 1.0)
#define COL_ACCENT_DOT      bld_color_hex(0xe81b35, 1.0)
#define COL_ACCENT_RICH     bld_color_hex(0xb81128, 1.0)
#define COL_ACCENT_BRIGHT   bld_color_hex(0xff6870, 1.0)
#define COL_ACCENT_DEEP     bld_color_hex(0x4a0410, 1.0)
#define COL_ACCENT_TEXT     bld_color_hex(0xff7579, 1.0)
#define COL_MENISCUS        bld_color_hex(0xff9482, 1.0)

/* Ink hierarchy (all readable tokens >= 4.5:1 against #1c1518 / #120e10) */
#define COL_TEXT_PRIMARY    bld_color_hex(0xf4eae4, 1.0)
#define COL_TEXT_BODY_SOFT  bld_color_hex(0xe2d8d3, 1.0)
#define COL_TEXT_ON_ACCENT  bld_color_hex(0xfff8f6, 1.0)
#define COL_TEXT_SECONDARY  bld_color_hex(0xc4b5b0, 1.0)
#define COL_TEXT_TERTIARY   bld_color_hex(0x9e8d92, 1.0)
#define COL_TEXT_DISABLED   bld_color_hex(0x827277, 1.0)
#define COL_TEXT_DIS_SUB    bld_color_hex(0x75666b, 1.0)

#define COL_SAGE            bld_color_hex(0x34c77b, 1.0)
#define COL_WARNING         bld_color_hex(0xf5a524, 1.0)
#define COL_ERROR           bld_color_hex(0xff5c67, 1.0)
#define COL_ENCRYPTED       bld_color_hex(0xff988a, 1.0)

/* Window geometry constants */
static const CGFloat kCompressW    = 440.0;
static const CGFloat kCompressH    = 646.0;
static const CGFloat kBrowseW      = 860.0;
static const CGFloat kBrowseH      = 580.0;
static const CGFloat kLogH         = 212.0;
static const CGFloat kTitleBarH    = 46.0;
static const CGFloat kProgressBarH = 10.0;

/* Full-window rising blood-fluid animation phases */
typedef enum BldFluidPhase {
    BLD_FLUID_IDLE      = 0,
    BLD_FLUID_RISING    = 1,
    BLD_FLUID_FILLING   = 2,
    BLD_FLUID_CELEBRATE = 3,
    BLD_FLUID_DRAINING  = 4,
    BLD_FLUID_RESTORING = 5
} BldFluidPhase;

static const double kCelebrateHoldSeconds = 1.7;
static const double kDrainDurationSeconds = 0.38;
static const double kRestoreFadeSeconds   = 0.24;
static const double kHideUiFadeSeconds    = 0.22;

/* ============================================================================
 * Format Catalog Descriptor
 * ========================================================================== */

typedef enum BldFormatGroup {
    BLD_GRP_CORE     = 0,
    BLD_GRP_OPTIONAL = 1,
    BLD_GRP_DEFERRED = 2
} BldFormatGroup;

typedef struct BldFormatMeta {
    int32_t        fmt;
    const char    *title;
    const char    *ext;
    const char    *shortcut_label;
    const char    *key_equiv;
    BldFormatGroup group;
    int32_t        tool_id;
    const char    *brew_cmd;
    int32_t        supports_level;
    int32_t        supports_split;
    int32_t        enc_mode;
    int32_t        min_pw_len;
    int32_t        supports_mac_meta;
    int32_t        is_streaming;
    int32_t        writable;
    const char    *enc_note;
} BldFormatMeta;

static const BldFormatMeta kFormatCatalog[] = {
    { BLD_FMT_ZIP,     "ZIP",     ".zip",     "⌃⇧Z", "z", BLD_GRP_CORE,     -1,              NULL,                    1, 2, BLD_ENC_AES256_ZIP, 1,  1, 0, 1, "AE-2 AES-256 · stock unzip cannot decrypt" },
    { BLD_FMT_TAR,     "TAR",     ".tar",     "⌃⇧T", "t", BLD_GRP_CORE,     -1,              NULL,                    0, 2, BLD_ENC_NONE,       0,  1, 1, 1, "TAR has no native encryption" },
    { BLD_FMT_TAR_GZ,  "GZIP",    ".tar.gz",  "⌃⇧G", "g", BLD_GRP_CORE,     -1,              NULL,                    1, 2, BLD_ENC_NONE,       0,  1, 1, 1, "GZIP has no native encryption" },
    { BLD_FMT_TAR_BZ2, "BZIP2",   ".tar.bz2", "⌃⇧B", "b", BLD_GRP_CORE,     -1,              NULL,                    1, 2, BLD_ENC_NONE,       0,  1, 1, 1, "BZIP2 has no native encryption" },
    { BLD_FMT_TAR_XZ,  "XZ",      ".tar.xz",  "⌃⇧X", "x", BLD_GRP_CORE,     -1,              NULL,                    1, 2, BLD_ENC_NONE,       0,  1, 1, 1, "XZ has no native encryption" },
    { BLD_FMT_AAR,     "AAR",     ".aar",     "⌃⇧A", "a", BLD_GRP_CORE,     -1,              NULL,                    1, 0, BLD_ENC_NONE,       0,  1, 0, 1, "Select AEA for encrypted Apple Archive" },
    { BLD_FMT_AEA,     "AEA",     ".aea",     "⌃⇧E", "e", BLD_GRP_CORE,     -1,              NULL,                    1, 0, BLD_ENC_AEA_SCRYPT, 17, 1, 1, 1, "Profile 5 scrypt · requires 17+ char password" },
    { BLD_FMT_DMG,     "DMG",     ".dmg",     "⌃⇧D", "d", BLD_GRP_CORE,     -1,              NULL,                    1, 0, BLD_ENC_AES256_DMG, 1,  0, 0, 1, "AES-256 disk image via diskutil" },
    { BLD_FMT_BR,      "BROTLI",  ".br",      "⌃⇧R", "r", BLD_GRP_CORE,     -1,              "brew install brotli",   1, 2, BLD_ENC_NONE,       0,  0, 1, 1, "Brotli has no native encryption" },
    { BLD_FMT_LZFSE,   "LZFSE",   ".lzfse",   "",    "",  BLD_GRP_CORE,     -1,              NULL,                    1, 2, BLD_ENC_NONE,       0,  0, 1, 1, "LZFSE has no native encryption" },
    { BLD_FMT_7Z,      "7Z",      ".7z",      "⌃⇧7", "7", BLD_GRP_OPTIONAL, BLD_TOOL_7ZZ,    "brew install sevenzip", 1, 2, BLD_ENC_AES256_7Z,  1,  1, 0, 1, "Encrypted .7z strictly requires 7zz" },
    { BLD_FMT_TAR_ZST, "ZSTD",    ".tar.zst", "⌃⇧S", "s", BLD_GRP_OPTIONAL, BLD_TOOL_ZSTD,   "brew install zstd",     1, 2, BLD_ENC_NONE,       0,  1, 1, 1, "ZSTD has no native encryption" },
    { BLD_FMT_LZIP,    "LZIP",    ".lz",      "⌃⇧L", "l", BLD_GRP_DEFERRED, -1,              "brew install lzip",     1, 2, BLD_ENC_NONE,       0,  0, 1, 1, "LZIP has no native encryption" },
    { BLD_FMT_LZ4,     "LZ4",     ".lz4",     "⌃⇧4", "4", BLD_GRP_DEFERRED, -1,              "brew install lz4",      1, 2, BLD_ENC_NONE,       0,  0, 1, 1, "LZ4 has no native encryption" },
    { BLD_FMT_XAR,     "XAR",     ".xar",     "",    "",  BLD_GRP_DEFERRED, -1,              NULL,                    1, 0, BLD_ENC_NONE,       0,  1, 0, 1, "XAR has no native encryption" },
    { BLD_FMT_ISO9660, "ISO",     ".iso",     "⌃⇧I", "i", BLD_GRP_DEFERRED, -1,              NULL,                    0, 0, BLD_ENC_NONE,       0,  0, 0, 1, "ISO-9660 has no native encryption" },
};
static const size_t kFormatCatalogCount = sizeof(kFormatCatalog) / sizeof(kFormatCatalog[0]);

static const BldFormatMeta *find_format_meta(int32_t fmt) {
    int32_t lookup = fmt;
    if (fmt == BLD_FMT_GZ) lookup = BLD_FMT_TAR_GZ;
    else if (fmt == BLD_FMT_BZ2) lookup = BLD_FMT_TAR_BZ2;
    else if (fmt == BLD_FMT_XZ) lookup = BLD_FMT_TAR_XZ;
    else if (fmt == BLD_FMT_ZST) lookup = BLD_FMT_TAR_ZST;
    for (size_t i = 0; i < kFormatCatalogCount; i++) {
        if (kFormatCatalog[i].fmt == lookup) return &kFormatCatalog[i];
    }
    return &kFormatCatalog[0];
}

static BOOL is_format_streaming_code(int32_t fmt) {
    switch (fmt) {
        case BLD_FMT_TAR:
        case BLD_FMT_TAR_GZ:
        case BLD_FMT_TAR_BZ2:
        case BLD_FMT_TAR_XZ:
        case BLD_FMT_TAR_ZST:
        case BLD_FMT_GZ:
        case BLD_FMT_BZ2:
        case BLD_FMT_XZ:
        case BLD_FMT_ZST:
        case BLD_FMT_LZ4:
        case BLD_FMT_BR:
        case BLD_FMT_LZFSE:
        case BLD_FMT_LZIP:
        case BLD_FMT_AEA:
            return YES;
        default:
            return NO;
    }
}

/* ============================================================================
 * Typography, SF Symbols & Geometry Helpers
 * ========================================================================== */

static NSFont *display_serif_font(CGFloat size, NSFontWeight weight) {
    NSFont *ny = nil;
    if (weight >= NSFontWeightBold) ny = [NSFont fontWithName:@"NewYork-Bold" size:size];
    else if (weight >= NSFontWeightSemibold) ny = [NSFont fontWithName:@"NewYork-Semibold" size:size];
    else ny = [NSFont fontWithName:@"NewYork-Regular" size:size];
    if (ny) return ny;
    NSFontDescriptor *desc = [[NSFont systemFontOfSize:size weight:weight].fontDescriptor
        fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif];
    if (desc) {
        NSFont *serif = [NSFont fontWithDescriptor:desc size:size];
        if (serif) return serif;
    }
    return [NSFont systemFontOfSize:size weight:weight];
}

static NSFont *display_serif_tabular_font(CGFloat size, NSFontWeight weight) {
    NSFont *base = display_serif_font(size, weight);
    NSDictionary *tnum = @{
        NSFontFeatureTypeIdentifierKey: @(kNumberSpacingType),
        NSFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)
    };
    NSFontDescriptor *fd = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        NSFontFeatureSettingsAttribute: @[tnum]
    }];
    return [NSFont fontWithDescriptor:fd size:size] ?: base;
}

static NSFont *tabular_sans_font(CGFloat size, NSFontWeight weight) {
    return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
}

static NSFont *mono_font(CGFloat size, NSFontWeight weight) {
    return [NSFont monospacedSystemFontOfSize:MAX(12.0, size) weight:weight];
}

static NSImage *bld_symbol(NSString *name, CGFloat ptSize, NSFontWeight weight, NSColor *color) {
    if (!name) return nil;
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!img) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration
        configurationWithPointSize:ptSize weight:weight];
    if (color) {
        NSImageSymbolConfiguration *colCfg = [NSImageSymbolConfiguration
            configurationWithHierarchicalColor:color];
        cfg = [cfg configurationByApplyingConfiguration:colCfg];
    }
    NSImage *res = [img imageWithSymbolConfiguration:cfg];
    if (res) {
        res.template = (color == nil);
    }
    return res ?: img;
}

static BOOL is_likely_incompressible_ext(NSString *path) {
    NSString *ext = path.pathExtension.lowercaseString;
    if (ext.length == 0) return NO;
    static NSSet<NSString *> *incomp = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        incomp = [NSSet setWithArray:@[
            @"zip", @"7z", @"gz", @"bz2", @"xz", @"zst", @"rar", @"dmg", @"aar", @"aea", @"lz4", @"br",
            @"jpg", @"jpeg", @"png", @"webp", @"heic", @"heif", @"gif",
            @"mp4", @"mov", @"mkv", @"webm", @"mp3", @"aac", @"m4a", @"flac", @"ogg", @"opus", @"pdf"
        ]];
    });
    return [incomp containsObject:ext];
}

static NSString *symbol_name_for_entry(NSString *path, BOOL isDir, BOOL isSymlink, BOOL isEncrypted, BOOL isUnsafe) {
    if (isUnsafe) return @"exclamationmark.triangle.fill";
    if (isEncrypted) return @"lock.fill";
    if (isDir) return @"folder.fill";
    if (isSymlink) return @"link";
    NSString *ext = path.pathExtension.lowercaseString;
    if ([@[@"c", @"h", @"m", @"mm", @"cpp", @"rs", @"go", @"py", @"js", @"ts", @"tsx", @"swift", @"blood", @"metal", @"sh", @"json", @"toml", @"yaml", @"yml", @"xml", @"html", @"css"] containsObject:ext]) {
        return @"chevron.left.forwardslash.chevron.right";
    }
    if ([@[@"png", @"jpg", @"jpeg", @"webp", @"heic", @"gif", @"svg", @"icns", @"tiff"] containsObject:ext]) {
        return @"photo";
    }
    if ([@[@"mp4", @"mov", @"mkv", @"webm", @"avi"] containsObject:ext]) {
        return @"film";
    }
    if ([@[@"mp3", @"wav", @"flac", @"m4a", @"aac", @"ogg", @"opus"] containsObject:ext]) {
        return @"music.note";
    }
    if ([@[@"zip", @"tar", @"gz", @"bz2", @"xz", @"zst", @"7z", @"rar", @"dmg", @"iso", @"aar", @"aea", @"xar"] containsObject:ext]) {
        return @"archivebox";
    }
    if ([@[@"md", @"txt", @"log", @"csv", @"rtf", @"pdf"] containsObject:ext]) {
        return @"doc.text";
    }
    return @"doc";
}

static NSColor *symbol_color_for_entry(BOOL isDir, BOOL isSymlink, BOOL isEncrypted, BOOL isUnsafe) {
    if (isUnsafe) return COL_ERROR;
    if (isEncrypted) return COL_ENCRYPTED;
    if (isDir) return bld_color_hex(0xe89ca2, 0.95);
    if (isSymlink) return COL_TEXT_TERTIARY;
    return COL_TEXT_SECONDARY;
}

static void draw_top_specular_rim(NSRect rect, CGFloat radius, CGFloat alpha) {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    if (!ctx || alpha <= 0.001) return;
    CGContextSaveGState(ctx);
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [clip addClip];
    NSBezierPath *line = [NSBezierPath bezierPath];
    CGFloat x0 = rect.origin.x + radius * 0.55;
    CGFloat x1 = rect.origin.x + rect.size.width - radius * 0.55;
    CGFloat y = rect.origin.y + 0.75;
    [line moveToPoint:NSMakePoint(x0, y)];
    [line lineToPoint:NSMakePoint(x1, y)];
    line.lineWidth = 1.0;
    [[NSColor colorWithSRGBRed:1.0 green:0.922 blue:0.902 alpha:alpha] setStroke];
    [line stroke];
    CGContextRestoreGState(ctx);
}

static NSString *format_bytes_str(uint64_t bytes) {
    if (bld_gui_core_format_bytes) {
        char buf[64];
        int32_t n = bld_gui_core_format_bytes(bytes, buf, sizeof(buf));
        if (n > 0) return [NSString stringWithUTF8String:buf];
    }
    if (bytes < 1000ULL) return [NSString stringWithFormat:@"%llu B", (unsigned long long)bytes];
    const char *units[] = { "B", "KB", "MB", "GB", "TB", "PB" };
    double val = (double)bytes;
    int u = 0;
    while (val >= 999.95 && u < 5) {
        val /= 1000.0;
        u++;
    }
    if (fabs(val - round(val)) < 0.05) {
        return [NSString stringWithFormat:@"%.0f %s", val, units[u]];
    }
    return [NSString stringWithFormat:@"%.1f %s", val, units[u]];
}

static int32_t detect_format_path(NSString *path) {
    if (!path || path.length == 0) return BLD_FMT_AUTO;
    const char *utf8 = path.UTF8String;
    if (!utf8) return BLD_FMT_AUTO;
    size_t len = strlen(utf8);
    if (bld_gui_core_detect_format) {
        int32_t r = bld_gui_core_detect_format(utf8, len);
        if (r > 0) return r;
    }
    NSString *lower = path.lastPathComponent.lowercaseString;
    if ([lower hasSuffix:@".tar.gz"] || [lower hasSuffix:@".tgz"]) return BLD_FMT_TAR_GZ;
    if ([lower hasSuffix:@".tar.bz2"] || [lower hasSuffix:@".tbz2"] || [lower hasSuffix:@".tbz"]) return BLD_FMT_TAR_BZ2;
    if ([lower hasSuffix:@".tar.xz"] || [lower hasSuffix:@".txz"]) return BLD_FMT_TAR_XZ;
    if ([lower hasSuffix:@".tar.zst"] || [lower hasSuffix:@".tzst"]) return BLD_FMT_TAR_ZST;
    if ([lower hasSuffix:@".zip"] || [lower hasSuffix:@".zipx"] || [lower hasSuffix:@".zip.001"]) return BLD_FMT_ZIP;
    if ([lower hasSuffix:@".tar"]) return BLD_FMT_TAR;
    if ([lower hasSuffix:@".gz"]) return BLD_FMT_GZ;
    if ([lower hasSuffix:@".bz2"]) return BLD_FMT_BZ2;
    if ([lower hasSuffix:@".xz"]) return BLD_FMT_XZ;
    if ([lower hasSuffix:@".zst"] || [lower hasSuffix:@".zstd"]) return BLD_FMT_ZST;
    if ([lower hasSuffix:@".7z"] || [lower hasSuffix:@".7z.001"]) return BLD_FMT_7Z;
    if ([lower hasSuffix:@".aar"]) return BLD_FMT_AAR;
    if ([lower hasSuffix:@".aea"]) return BLD_FMT_AEA;
    if ([lower hasSuffix:@".dmg"]) return BLD_FMT_DMG;
    if ([lower hasSuffix:@".br"] || [lower hasSuffix:@".brotli"]) return BLD_FMT_BR;
    if ([lower hasSuffix:@".lz4"]) return BLD_FMT_LZ4;
    if ([lower hasSuffix:@".lzfse"]) return BLD_FMT_LZFSE;
    if ([lower hasSuffix:@".lz"] || [lower hasSuffix:@".lzip"]) return BLD_FMT_LZIP;
    if ([lower hasSuffix:@".xar"]) return BLD_FMT_XAR;
    if ([lower hasSuffix:@".iso"]) return BLD_FMT_ISO9660;
    if ([lower hasSuffix:@".rar"]) return BLD_FMT_RAR;
    return BLD_FMT_AUTO;
}

static int32_t parse_split_input(NSString *text, uint64_t *bytes_out, NSString **err_out) {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (bytes_out) *bytes_out = 0;
        if (err_out) *err_out = nil;
        return 0;
    }
    const char *utf8 = trimmed.UTF8String;
    if (bld_gui_core_parse_split_size && utf8) {
        uint64_t b = 0;
        char ebuf[256] = {0};
        int32_t rc = bld_gui_core_parse_split_size(utf8, strlen(utf8), &b, ebuf, sizeof(ebuf));
        if (bytes_out) *bytes_out = b;
        if (err_out) *err_out = (ebuf[0] != '\0') ? [NSString stringWithUTF8String:ebuf] : nil;
        return rc;
    }
    char *end = NULL;
    double v = strtod(utf8, &end);
    if (end == utf8 || v <= 0.0) {
        if (err_out) *err_out = @"Invalid size (try 5 MB, 512 KB, 1 GiB)";
        return -1;
    }
    while (*end == ' ' || *end == '\t') end++;
    NSString *unit = [[NSString stringWithUTF8String:end] lowercaseString];
    double mult = 1.0;
    if (unit.length == 0 || [unit isEqualToString:@"b"]) mult = 1.0;
    else if ([unit isEqualToString:@"k"] || [unit isEqualToString:@"kb"]) mult = 1000.0;
    else if ([unit isEqualToString:@"kib"]) mult = 1024.0;
    else if ([unit isEqualToString:@"m"] || [unit isEqualToString:@"mb"]) mult = 1000.0 * 1000.0;
    else if ([unit isEqualToString:@"mib"]) mult = 1024.0 * 1024.0;
    else if ([unit isEqualToString:@"g"] || [unit isEqualToString:@"gb"]) mult = 1000.0 * 1000.0 * 1000.0;
    else if ([unit isEqualToString:@"gib"]) mult = 1024.0 * 1024.0 * 1024.0;
    else {
        if (err_out) *err_out = @"Use KB, MB, GB, KiB, MiB, GiB";
        return -1;
    }
    uint64_t total = (uint64_t)(v * mult);
    if (total < 65536ULL) {
        if (err_out) *err_out = @"Minimum split size is 64 KB";
        return -1;
    }
    if (bytes_out) *bytes_out = total;
    if (err_out) *err_out = nil;
    return 1;
}

static NSString *level_stop_name(int32_t stop) {
    switch (stop) {
        case 0: return @"Store";
        case 1: return @"Fastest";
        case 2: return @"Fast";
        case 3: return @"Normal";
        case 4: return @"Better";
        default: return @"Ultra";
    }
}

static NSString *level_backend_label(int32_t fmt, int32_t stop) {
    if (bld_gui_core_level_label) {
        char buf[96] = {0};
        int32_t n = bld_gui_core_level_label(fmt, stop, buf, sizeof(buf));
        if (n > 0) return [NSString stringWithUTF8String:buf];
    }
    if (fmt == BLD_FMT_TAR || fmt == BLD_FMT_ISO9660) return @"no compression";
    return [NSString stringWithFormat:@"level %d", stop];
}

static uint64_t compute_path_bytes_and_items(NSString *path, NSMutableArray<NSDictionary *> * _Nullable breakdownOut) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) return 0;
    if (!isDir) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        uint64_t sz = [attrs fileSize];
        if (breakdownOut) {
            [breakdownOut addObject:@{
                @"name": path.lastPathComponent ?: @"file",
                @"bytes": @(sz),
                @"incompressible": @(is_likely_incompressible_ext(path))
            }];
        }
        return sz;
    }
    uint64_t sum = 0;
    NSMutableDictionary<NSString *, NSNumber *> *topSizes = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *topIncomp = [NSMutableDictionary dictionary];
    NSString *rootStd = path.stringByStandardizingPath;
    NSDirectoryEnumerator *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:path]
                         includingPropertiesForKeys:@[NSURLFileSizeKey, NSURLIsRegularFileKey]
                                            options:0
                                       errorHandler:nil];
    NSUInteger scanned = 0;
    for (NSURL *url in en) {
        if (++scanned > 20000) break;
        NSNumber *isReg = nil;
        if ([url getResourceValue:&isReg forKey:NSURLIsRegularFileKey error:nil] && isReg.boolValue) {
            NSNumber *szNum = nil;
            if ([url getResourceValue:&szNum forKey:NSURLFileSizeKey error:nil]) {
                uint64_t fsz = szNum.unsignedLongLongValue;
                sum += fsz;
                if (breakdownOut) {
                    NSString *full = url.path.stringByStandardizingPath;
                    NSString *rel = [full hasPrefix:rootStd]
                        ? [[full substringFromIndex:rootStd.length] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]]
                        : url.lastPathComponent;
                    NSArray<NSString *> *parts = [rel componentsSeparatedByString:@"/"];
                    NSString *key = parts.firstObject.length > 0 ? parts.firstObject : url.lastPathComponent;
                    topSizes[key] = @(topSizes[key].unsignedLongLongValue + fsz);
                    if (is_likely_incompressible_ext(full)) {
                        topIncomp[key] = @(topIncomp[key].unsignedLongLongValue + fsz);
                    }
                }
            }
        }
    }
    if (breakdownOut) {
        if (topSizes.count > 0) {
            for (NSString *k in topSizes) {
                uint64_t b = topSizes[k].unsignedLongLongValue;
                uint64_t inc = topIncomp[k].unsignedLongLongValue;
                [breakdownOut addObject:@{
                    @"name": k,
                    @"bytes": @(b),
                    @"incompressible": @((b > 0 && inc * 2 >= b) ? YES : NO)
                }];
            }
        } else {
            [breakdownOut addObject:@{
                @"name": path.lastPathComponent ?: @"folder",
                @"bytes": @(sum),
                @"incompressible": @NO
            }];
        }
    }
    return sum;
}

static NSString *resolve_shader_source(const char *override_path, NSString **resolved_path_out) {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (override_path && override_path[0] != '\0') {
        [candidates addObject:[NSString stringWithUTF8String:override_path]];
    }
    NSString *resPath = [[NSBundle mainBundle] resourcePath];
    if (resPath.length > 0) {
        [candidates addObject:[resPath stringByAppendingPathComponent:@"bld_shaders.metal"]];
    }
    char exePath[2048];
    uint32_t exeSize = sizeof(exePath);
    if (_NSGetExecutablePath(exePath, &exeSize) == 0) {
        NSString *exeDir = [[NSString stringWithUTF8String:exePath] stringByDeletingLastPathComponent];
        [candidates addObject:[exeDir stringByAppendingPathComponent:@"../Resources/bld_shaders.metal"]];
        [candidates addObject:[exeDir stringByAppendingPathComponent:@"../../native/bld_shaders.metal"]];
        [candidates addObject:[exeDir stringByAppendingPathComponent:@"../native/bld_shaders.metal"]];
        [candidates addObject:[exeDir stringByAppendingPathComponent:@"bld_shaders.metal"]];
    }
    [candidates addObject:@"native/bld_shaders.metal"];

    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *raw in candidates) {
        NSString *cand = raw.stringByStandardizingPath;
        if ([fm isReadableFileAtPath:cand]) {
            NSString *src = [NSString stringWithContentsOfFile:cand encoding:NSUTF8StringEncoding error:nil];
            if (src.length > 0) {
                if (resolved_path_out) *resolved_path_out = cand;
                return src;
            }
        }
    }
    return nil;
}

static NSString *scrub_secret(NSString *line, NSString *secret) {
    if (!line || !secret || secret.length == 0) return line ?: @"";
    return [line stringByReplacingOccurrencesOfString:secret withString:@"[REDACTED]"];
}

/* ============================================================================
 * Shared Metal Shader Pipeline Context
 * ========================================================================== */

@interface BldMetalContext : NSObject
@property (nonatomic, strong, nullable) id<MTLDevice> device;
@property (nonatomic, strong, nullable) id<MTLCommandQueue> queue;
@property (nonatomic, strong, nullable) id<MTLRenderPipelineState> backdropPipeline;
@property (nonatomic, strong, nullable) id<MTLRenderPipelineState> progressPipeline;
@property (nonatomic, strong, nullable) id<MTLRenderPipelineState> tileBloodPipeline;
@property (nonatomic, assign) BOOL available;
@property (nonatomic, copy) NSString *statusNote;
- (instancetype)initWithShaderOverride:(const char *)overridePath;
@end

@implementation BldMetalContext
- (instancetype)initWithShaderOverride:(const char *)overridePath {
    self = [super init];
    if (!self) return nil;

    NSString *resolved = nil;
    NSString *source = resolve_shader_source(overridePath, &resolved);
    if (!source) {
        _statusNote = @"bld_shaders.metal not found; using flat obsidian fallback";
        return self;
    }
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) {
        _statusNote = @"Metal device unavailable; using flat obsidian fallback";
        return self;
    }
    NSError *err = nil;
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
    opts.languageVersion = MTLLanguageVersion3_0;
    id<MTLLibrary> lib = [dev newLibraryWithSource:source options:opts error:&err];
    if (!lib) {
        _statusNote = [NSString stringWithFormat:@"Metal shader compile failed (%@); flat fallback",
                       err.localizedDescription ?: @"unknown error"];
        return self;
    }

    id<MTLFunction> vfn = [lib newFunctionWithName:@"bld_fullscreen_vertex"];
    id<MTLFunction> bfn = [lib newFunctionWithName:@"bld_backdrop_fragment"];
    id<MTLFunction> pfn = [lib newFunctionWithName:@"bld_progress_fragment"];
    if (!vfn || !bfn || !pfn) {
        _statusNote = @"Metal shader entry points missing; flat fallback";
        return self;
    }

    MTLRenderPipelineDescriptor *bd = [[MTLRenderPipelineDescriptor alloc] init];
    bd.vertexFunction = vfn;
    bd.fragmentFunction = bfn;
    bd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
    id<MTLRenderPipelineState> bps = [dev newRenderPipelineStateWithDescriptor:bd error:&err];
    if (!bps) {
        _statusNote = [NSString stringWithFormat:@"Backdrop pipeline failed (%@); flat fallback",
                       err.localizedDescription ?: @"unknown"];
        return self;
    }

    MTLRenderPipelineDescriptor *pd = [[MTLRenderPipelineDescriptor alloc] init];
    pd.vertexFunction = vfn;
    pd.fragmentFunction = pfn;
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
    pd.colorAttachments[0].blendingEnabled = YES;
    pd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    pd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    pd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    pd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    pd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    pd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    id<MTLRenderPipelineState> pps = [dev newRenderPipelineStateWithDescriptor:pd error:&err];
    if (!pps) {
        _statusNote = [NSString stringWithFormat:@"Progress pipeline failed (%@); flat fallback",
                       err.localizedDescription ?: @"unknown"];
        return self;
    }

    _device = dev;
    _queue = [dev newCommandQueue];
    _backdropPipeline = bps;
    _progressPipeline = pps;

    /* Optional instanced Leech blood-tank tile pipeline */
    id<MTLFunction> tvfn = [lib newFunctionWithName:@"bld_tile_blood_vertex"];
    id<MTLFunction> tffn = [lib newFunctionWithName:@"bld_tile_blood_fragment"];
    if (tvfn && tffn) {
        MTLRenderPipelineDescriptor *td = [[MTLRenderPipelineDescriptor alloc] init];
        td.vertexFunction = tvfn;
        td.fragmentFunction = tffn;
        td.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
        td.colorAttachments[0].blendingEnabled = YES;
        td.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        td.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        td.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        td.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        td.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
        td.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        NSError *terr = nil;
        _tileBloodPipeline = [dev newRenderPipelineStateWithDescriptor:td error:&terr];
    }

    _available = YES;
    _statusNote = [NSString stringWithFormat:@"Metal ready (%@ · %@%@)",
                   dev.name ?: @"GPU", resolved.lastPathComponent ?: @"bld_shaders.metal",
                   _tileBloodPipeline ? @" · tile_blood" : @""];
    return self;
}
@end

static CGImageRef render_pipeline_to_cgimage(
    BldMetalContext *ctx,
    id<MTLRenderPipelineState> pipeline,
    BldShaderUniforms uniforms,
    NSUInteger width,
    NSUInteger height,
    BOOL clearTransparent
) {
    if (!ctx.available || !pipeline || width == 0 || height == 0) return NULL;
    MTLTextureDescriptor *td = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                     width:width
                                    height:height
                                 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [ctx.device newTextureWithDescriptor:td];
    if (!tex) return NULL;

    id<MTLCommandBuffer> cb = [ctx.queue commandBuffer];
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = tex;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = clearTransparent
        ? MTLClearColorMake(0.0, 0.0, 0.0, 0.0)
        : MTLClearColorMake(0.0028, 0.0020, 0.0024, 1.0);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:pipeline];
    [enc setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];

    size_t bpr = width * 4;
    uint8_t *bytes = malloc(bpr * height);
    if (!bytes) return NULL;
    [tex getBytes:bytes bytesPerRow:bpr fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef cg = CGBitmapContextCreate(
        bytes, width, height, 8, bpr, cs,
        kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst
    );
    CGImageRef img = cg ? CGBitmapContextCreateImage(cg) : NULL;
    if (cg) CGContextRelease(cg);
    CGColorSpaceRelease(cs);
    free(bytes);
    return img;
}

/* ============================================================================
 * Browse Archive Entry Model
 * ========================================================================== */

@interface BldBrowseEntry : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, assign) int64_t size;
@property (nonatomic, assign) int64_t packedSize;
@property (nonatomic, assign) int64_t mtime;
@property (nonatomic, assign) uint32_t mode;
@property (nonatomic, assign) BOOL isDir;
@property (nonatomic, assign) BOOL isEncrypted;
@property (nonatomic, assign) BOOL isSymlink;
@property (nonatomic, assign) BOOL isUnsafe;
@property (nonatomic, copy) NSString *linkTarget;
@property (nonatomic, copy) NSString *flagsText;
@property (nonatomic, copy) NSString *ratioText;
@property (nonatomic, assign) double ratioVal;
@end

@implementation BldBrowseEntry
@end

/* ============================================================================
 * Custom Visual Components (CoreGraphics drawRect = crisp live AND screenshot!)
 * ========================================================================== */

@interface BldFlippedView : NSView
@end
@implementation BldFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface BldMetalSurfaceView : NSView
@property (nonatomic, strong) BldMetalContext *metalCtx;
@property (nonatomic, assign) BOOL isProgressBar;
@property (nonatomic, assign) BldShaderUniforms uniforms;
@property (nonatomic, strong, nullable) CAMetalLayer *metalLayer;
@property (nonatomic, strong, nullable) CAGradientLayer *fallbackGrad;
@property (nonatomic, strong, nullable) CALayer *fallbackFill;
- (instancetype)initWithFrame:(NSRect)frame context:(BldMetalContext *)ctx progressBar:(BOOL)isBar;
- (void)renderFrame;
- (CGImageRef)snapshotCGImageAtScale:(CGFloat)scale;
@end

@implementation BldMetalSurfaceView
- (instancetype)initWithFrame:(NSRect)frame context:(BldMetalContext *)ctx progressBar:(BOOL)isBar {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _metalCtx = ctx;
    _isProgressBar = isBar;
    self.wantsLayer = YES;
    self.layer = [CALayer layer];
    self.layer.masksToBounds = YES;
    if (isBar) {
        self.layer.cornerRadius = 5.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (ctx.available) {
        CAMetalLayer *ml = [CAMetalLayer layer];
        ml.device = ctx.device;
        ml.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
        ml.framebufferOnly = NO;
        ml.opaque = !isBar;
        ml.contentsScale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
        ml.frame = self.bounds;
        ml.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [self.layer addSublayer:ml];
        _metalLayer = ml;
    } else if (isBar) {
        self.layer.backgroundColor = COL_BG_TILE_DEEP.CGColor;
        CALayer *fill = [CALayer layer];
        fill.backgroundColor = COL_ACCENT_TOP.CGColor;
        fill.cornerRadius = 5.0;
        [self.layer addSublayer:fill];
        _fallbackFill = fill;
    } else {
        CAGradientLayer *g = [CAGradientLayer layer];
        g.colors = @[
            (__bridge id)bld_color_hex(0x22080d, 1.0).CGColor,
            (__bridge id)COL_BG_CANVAS.CGColor,
            (__bridge id)bld_color_hex(0x13090c, 1.0).CGColor
        ];
        g.startPoint = CGPointMake(0.5, 1.0);
        g.endPoint = CGPointMake(0.5, 0.0);
        g.frame = self.bounds;
        g.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [self.layer addSublayer:g];
        _fallbackGrad = g;
    }
    if (isBar) {
        [self setAccessibilityRole:NSAccessibilityProgressIndicatorRole];
        [self setAccessibilityLabel:@"Archive operation progress"];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)layout {
    [super layout];
    CGFloat scale = self.window.backingScaleFactor ?: (NSScreen.mainScreen.backingScaleFactor ?: 2.0);
    if (_metalLayer) {
        _metalLayer.frame = self.bounds;
        _metalLayer.contentsScale = scale;
        _metalLayer.drawableSize = CGSizeMake(
            MAX(1.0, self.bounds.size.width * scale),
            MAX(1.0, self.bounds.size.height * scale)
        );
    }
    if (_fallbackGrad) _fallbackGrad.frame = self.bounds;
    if (_isProgressBar) self.layer.cornerRadius = MAX(3.0, self.bounds.size.height * 0.5);
    [self renderFrame];
}

- (void)renderFrame {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 1.0 || h < 1.0) return;

    CGFloat scale = self.window.backingScaleFactor ?: (NSScreen.mainScreen.backingScaleFactor ?: 2.0);
    BldShaderUniforms u = _uniforms;
    u.viewport_px[0] = (float)(w * scale);
    u.viewport_px[1] = (float)(h * scale);

    if (_metalLayer && _metalCtx.available) {
        _metalLayer.drawableSize = CGSizeMake(MAX(1.0, w * scale), MAX(1.0, h * scale));
        id<MTLRenderPipelineState> pso = _isProgressBar
            ? _metalCtx.progressPipeline
            : _metalCtx.backdropPipeline;
        id<CAMetalDrawable> drawable = [_metalLayer nextDrawable];
        if (!drawable) return;

        id<MTLCommandBuffer> cb = [_metalCtx.queue commandBuffer];
        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        rpd.colorAttachments[0].texture = drawable.texture;
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        rpd.colorAttachments[0].clearColor = _isProgressBar
            ? MTLClearColorMake(0.0, 0.0, 0.0, 0.0)
            : MTLClearColorMake(0.0028, 0.0020, 0.0024, 1.0);
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        [enc setRenderPipelineState:pso];
        [enc setFragmentBytes:&u length:sizeof(u) atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding];
        [cb presentDrawable:drawable];
        [cb commit];
    } else if (_fallbackFill) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        CGFloat frac = (u.progress < 0.0f) ? 1.0 : fmax(0.0, fmin(1.0, u.progress));
        _fallbackFill.frame = CGRectMake(0, 0, MAX(0, w * frac), h);
        _fallbackFill.backgroundColor = (u.mode == 3u) ? COL_ERROR.CGColor : COL_ACCENT_TOP.CGColor;
        [CATransaction commit];
    }
}

- (CGImageRef)snapshotCGImageAtScale:(CGFloat)scale {
    NSUInteger pw = (NSUInteger)MAX(1.0, round(self.bounds.size.width * scale));
    NSUInteger ph = (NSUInteger)MAX(1.0, round(self.bounds.size.height * scale));
    BldShaderUniforms u = _uniforms;
    u.viewport_px[0] = (float)pw;
    u.viewport_px[1] = (float)ph;
    id<MTLRenderPipelineState> pso = _isProgressBar
        ? _metalCtx.progressPipeline
        : _metalCtx.backdropPipeline;
    return render_pipeline_to_cgimage(_metalCtx, pso, u, pw, ph, _isProgressBar);
}
@end

/* Stepped Obsidian Elevation Surface (NO boxy outer borders!) */
@interface BldSurfaceView : NSView
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, strong) NSColor *topColor;
@property (nonatomic, strong) NSColor *bottomColor;
@property (nonatomic, assign) CGFloat specAlpha;
@property (nonatomic, assign) CGFloat scrimBoost;
@end

@implementation BldSurfaceView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _cornerRadius = 14.0;
    _topColor = bld_color_hex(0x161113, 0.90);
    _bottomColor = bld_color_hex(0x100c0e, 0.94);
    _specAlpha = 0.085;
    _scrimBoost = 0.0;
    self.wantsLayer = YES;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:_cornerRadius yRadius:_cornerRadius];
    NSColor *tc = (_scrimBoost > 0.01) ? [_topColor colorWithAlphaComponent:fmin(0.97, _topColor.alphaComponent + 0.07 * _scrimBoost)] : _topColor;
    NSColor *bc = (_scrimBoost > 0.01) ? [_bottomColor colorWithAlphaComponent:fmin(0.98, _bottomColor.alphaComponent + 0.04 * _scrimBoost)] : _bottomColor;
    NSGradient *grad = [[NSGradient alloc] initWithStartingColor:tc endingColor:bc];
    [grad drawInBezierPath:path angle:90.0];
    /* Ultra-subtle top specular rim instead of a 4-sided cage border */
    draw_top_specular_rim(r, _cornerRadius, _specAlpha + 0.06 * _scrimBoost);
}
@end

/* Full-Window Completion Celebration Overlay (shown over mode=5 blood glass!) */
@interface BldCelebrationOverlayView : NSView
@property (nonatomic, copy) NSString *sizeText;
@property (nonatomic, copy) NSString *timeText;
@property (nonatomic, copy) NSString *detailText;
@property (nonatomic, assign) CGFloat contentScale;
@property (nonatomic, copy) void (^onDismiss)(void);
@end

@implementation BldCelebrationOverlayView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _sizeText = @"132 MB";
    _timeText = @"24.3 s";
    _detailText = @"390 MB → 132 MB · 66.2% saved";
    _contentScale = 1.0;
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilityGroupRole];
    [self setAccessibilityLabel:@"Compression completed"];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (_onDismiss) _onDismiss();
}
- (void)keyDown:(NSEvent *)event {
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length > 0) {
        unichar c = [chars characterAtIndex:0];
        if (c == ' ' || c == 0x1b || c == '\r' || c == '\n') {
            if (_onDismiss) _onDismiss();
            return;
        }
    }
    [super keyDown:event];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    if (!ctx) return;
    NSRect r = self.bounds;
    CGFloat cx = r.size.width * 0.5;
    CGFloat cy = r.size.height * 0.5;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, cx, cy);
    CGContextScaleCTM(ctx, _contentScale, _contentScale);
    CGContextTranslateCTM(ctx, -cx, -cy);

    NSColor *boneBright = bld_color_hex(0xf8f1ec, 1.0);
    NSColor *boneSub    = [bld_color_hex(0xf4eae4, 1.0) colorWithAlphaComponent:0.92];
    NSColor *boneQuiet  = [bld_color_hex(0xf4eae4, 1.0) colorWithAlphaComponent:0.78];

    NSShadow *heroShadow = [[NSShadow alloc] init];
    heroShadow.shadowColor = bld_color_hex(0x140205, 0.72);
    heroShadow.shadowOffset = NSMakeSize(0, -3.0);
    heroShadow.shadowBlurRadius = 18.0;

    NSShadow *softShadow = [[NSShadow alloc] init];
    softShadow.shadowColor = bld_color_hex(0x140205, 0.58);
    softShadow.shadowOffset = NSMakeSize(0, -1.5);
    softShadow.shadowBlurRadius = 10.0;

    NSDictionary *sizeAttrs = @{
        NSFontAttributeName: display_serif_tabular_font(56.0, NSFontWeightBold),
        NSForegroundColorAttributeName: boneBright,
        NSShadowAttributeName: heroShadow,
        NSKernAttributeName: @(-1.0)
    };
    NSDictionary *timeAttrs = @{
        NSFontAttributeName: tabular_sans_font(23.0, NSFontWeightSemibold),
        NSForegroundColorAttributeName: boneSub,
        NSShadowAttributeName: softShadow
    };
    NSDictionary *detailAttrs = @{
        NSFontAttributeName: tabular_sans_font(13.0, NSFontWeightRegular),
        NSForegroundColorAttributeName: boneQuiet,
        NSShadowAttributeName: softShadow
    };

    NSImage *checkImg = bld_symbol(@"checkmark.circle", 34.0, NSFontWeightRegular, [boneBright colorWithAlphaComponent:0.92]);
    CGFloat iconH = checkImg ? checkImg.size.height : 34.0;
    CGFloat iconW = checkImg ? checkImg.size.width  : 34.0;
    NSSize szS = [_sizeText sizeWithAttributes:sizeAttrs];
    NSSize tmS = [_timeText sizeWithAttributes:timeAttrs];
    NSSize dtS = [_detailText sizeWithAttributes:detailAttrs];

    CGFloat totalH = iconH + 14.0 + szS.height + 6.0 + tmS.height + 10.0 + dtS.height;
    CGFloat y = round(cy - totalH * 0.5) - 6.0;

    if (checkImg) {
        CGContextSaveGState(ctx);
        CGColorRef glow = CGColorCreateSRGB(0.08, 0.01, 0.02, 0.55);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, -2.0), 14.0, glow);
        CGColorRelease(glow);
        [checkImg drawInRect:NSMakeRect(round(cx - iconW * 0.5), y, iconW, iconH)
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:1.0
              respectFlipped:YES
                       hints:nil];
        CGContextRestoreGState(ctx);
    }
    y += iconH + 14.0;

    [_sizeText drawAtPoint:NSMakePoint(round(cx - szS.width * 0.5), y) withAttributes:sizeAttrs];
    y += szS.height + 6.0;

    [_timeText drawAtPoint:NSMakePoint(round(cx - tmS.width * 0.5), y) withAttributes:timeAttrs];
    y += tmS.height + 10.0;

    [_detailText drawAtPoint:NSMakePoint(round(cx - dtS.width * 0.5), y) withAttributes:detailAttrs];

    CGContextRestoreGState(ctx);
}
@end

/* Subtle horizontal hairline divider */
@interface BldHairlineView : NSView
@end
@implementation BldHairlineView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [COL_HAIRLINE setFill];
    NSRectFill(NSMakeRect(0, 0, self.bounds.size.width, 1.0));
}
@end

/* Quiet 7pt Status Indicator Dot */
@interface BldStatusDotView : NSView
@property (nonatomic, strong) NSColor *dotColor;
@property (nonatomic, assign) BOOL glowing;
@end
@implementation BldStatusDotView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _dotColor = COL_TEXT_DISABLED;
    return self;
}
- (void)setDotColor:(NSColor *)dotColor { _dotColor = dotColor; [self setNeedsDisplay:YES]; }
- (void)setGlowing:(BOOL)glowing { _glowing = glowing; [self setNeedsDisplay:YES]; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGFloat cx = self.bounds.size.width * 0.5;
    CGFloat cy = self.bounds.size.height * 0.5;
    if (_glowing) {
        NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - 6.0, cy - 6.0, 12.0, 12.0)];
        [[_dotColor colorWithAlphaComponent:0.26] setFill];
        [halo fill];
    }
    NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - 3.25, cy - 3.25, 6.5, 6.5)];
    [_dotColor setFill];
    [dot fill];
}
@end

/* Anodized Action Button (Primary Crimson / Secondary / Ghost / Danger / Icon) */
typedef enum BldButtonStyle {
    BLD_BTN_PRIMARY   = 0,
    BLD_BTN_SECONDARY = 1,
    BLD_BTN_GHOST     = 2,
    BLD_BTN_DANGER    = 3
} BldButtonStyle;

@interface BldActionButton : NSButton
@property (nonatomic, assign) BldButtonStyle btnStyle;
@property (nonatomic, copy, nullable) NSString *symbolName;
@property (nonatomic, assign) CGFloat symbolSize;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL activeTint;
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString * _Nullable)sym style:(BldButtonStyle)style target:(id)target action:(SEL)action;
@end

@implementation BldActionButton
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString * _Nullable)sym style:(BldButtonStyle)style target:(id)target action:(SEL)action {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _btnStyle = style;
    _symbolName = sym;
    _symbolSize = (style == BLD_BTN_PRIMARY) ? 14.0 : 13.0;
    self.title = title ?: @"";
    self.target = target;
    self.action = action;
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleShadowlessSquare;
    self.buttonType = NSButtonTypeMomentaryPushIn;
    self.wantsLayer = YES;
    self.layer.cornerRadius = (style == BLD_BTN_PRIMARY) ? 10.0 : 8.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.font = (style == BLD_BTN_PRIMARY)
        ? [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold]
        : [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    self.focusRingType = NSFocusRingTypeExterior;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)applyPressScale:(CGFloat)scale {
    if (!self.layer) return;
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    CGPoint center = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
    CATransform3D t = CATransform3DIdentity;
    t = CATransform3DTranslate(t, center.x, center.y, 0);
    t = CATransform3DScale(t, scale, scale, 1.0);
    t = CATransform3DTranslate(t, -center.x, -center.y, 0);
    if (reduce) {
        self.layer.transform = t;
        return;
    }
    CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:@"transform"];
    anim.mass = 0.7;
    anim.stiffness = 440.0;
    anim.damping = 28.0;
    anim.initialVelocity = 0.0;
    anim.duration = anim.settlingDuration;
    anim.fromValue = [NSValue valueWithCATransform3D:self.layer.presentationLayer ? self.layer.presentationLayer.transform : self.layer.transform];
    anim.toValue = [NSValue valueWithCATransform3D:t];
    self.layer.transform = t;
    [self.layer addAnimation:anim forKey:@"detentPress"];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; _hovered = NO;  [self setNeedsDisplay:YES]; }
- (void)setEnabled:(BOOL)enabled { [super setEnabled:enabled]; [self setNeedsDisplay:YES]; }
- (void)setTitle:(NSString *)title { [super setTitle:title]; [self setNeedsDisplay:YES]; }
- (void)setBtnStyle:(BldButtonStyle)btnStyle { _btnStyle = btnStyle; [self setNeedsDisplay:YES]; }
- (void)setActiveTint:(BOOL)activeTint { _activeTint = activeTint; [self setNeedsDisplay:YES]; }

- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    _pressed = YES;
    [self applyPressScale:0.982];
    [self setNeedsDisplay:YES];
    NSEvent *next = event;
    while (YES) {
        next = [self.window nextEventMatchingMask:(NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged)];
        NSPoint pt = [self convertPoint:next.locationInWindow fromView:nil];
        BOOL inside = NSPointInRect(pt, self.bounds);
        if (next.type == NSEventTypeLeftMouseUp) {
            _pressed = NO;
            [self applyPressScale:1.0];
            [self setNeedsDisplay:YES];
            if (inside && self.target && self.action) {
                [NSApp sendAction:self.action to:self.target from:self];
            }
            break;
        }
        if (inside != _pressed) {
            _pressed = inside;
            [self applyPressScale:inside ? 0.982 : 1.0];
            [self setNeedsDisplay:YES];
        }
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    CGFloat radius = (_btnStyle == BLD_BTN_PRIMARY || _btnStyle == BLD_BTN_DANGER) ? 10.0 : 8.0;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
    NSColor *fg = COL_TEXT_PRIMARY;

    if (!self.enabled) {
        if (_btnStyle == BLD_BTN_PRIMARY) {
            [[bld_color_hex(0x3a181e, 0.72) colorWithAlphaComponent:0.72] setFill];
            [path fill];
            draw_top_specular_rim(r, radius, 0.06);
            fg = bld_color_hex(0xb8a2a6, 0.72);
        } else if (_btnStyle == BLD_BTN_SECONDARY) {
            [bld_color_hex(0x161113, 0.75) setFill];
            [path fill];
            fg = COL_TEXT_DISABLED;
        } else {
            fg = COL_TEXT_DISABLED;
        }
    } else if (_btnStyle == BLD_BTN_PRIMARY) {
        NSColor *topC = _pressed ? bld_color_hex(0xc4142d, 1.0) : (_hovered ? bld_color_hex(0xf02b44, 1.0) : COL_ACCENT_TOP);
        NSColor *botC = _pressed ? bld_color_hex(0x7c0817, 1.0) : (_hovered ? bld_color_hex(0xb01025, 1.0) : COL_ACCENT_BOT);
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:topC endingColor:botC];
        [g drawInBezierPath:path angle:90.0];
        draw_top_specular_rim(r, radius, _hovered ? 0.42 : 0.30);
        fg = COL_TEXT_ON_ACCENT;
    } else if (_btnStyle == BLD_BTN_DANGER) {
        NSColor *topC = _hovered ? bld_color_hex(0x7c1426, 0.96) : bld_color_hex(0x5a0b19, 0.96);
        NSColor *botC = _hovered ? bld_color_hex(0x520916, 0.96) : bld_color_hex(0x3a0510, 0.96);
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:topC endingColor:botC];
        [g drawInBezierPath:path angle:90.0];
        draw_top_specular_rim(r, radius, 0.22);
        [bld_color_hex(0xff5c67, 0.45) setStroke];
        path.lineWidth = 1.0;
        [path stroke];
        fg = COL_TEXT_ON_ACCENT;
    } else if (_btnStyle == BLD_BTN_SECONDARY) {
        NSColor *fill = _pressed ? bld_color_hex(0x21181c, 1.0) : (_hovered ? COL_BG_HOVER : COL_BG_ELEVATED);
        [fill setFill];
        [path fill];
        draw_top_specular_rim(r, radius, _hovered ? 0.14 : 0.085);
        fg = _hovered ? COL_TEXT_PRIMARY : COL_TEXT_BODY_SOFT;
    } else {
        if (_activeTint) {
            [COL_BG_ACTIVE_PILL setFill];
            [path fill];
            draw_top_specular_rim(r, radius, 0.14);
            fg = COL_TEXT_PRIMARY;
        } else if (_hovered || _pressed) {
            [bld_color_hex(0x1f171a, _pressed ? 0.95 : 0.85) setFill];
            [path fill];
            draw_top_specular_rim(r, radius, 0.08);
            fg = COL_TEXT_PRIMARY;
        } else {
            fg = COL_TEXT_SECONDARY;
        }
    }

    NSString *title = self.title ?: @"";
    NSFont *font = self.font ?: [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    NSImage *sym = (_symbolName.length > 0) ? bld_symbol(_symbolName, _symbolSize, (_btnStyle == BLD_BTN_PRIMARY ? NSFontWeightSemibold : NSFontWeightMedium), fg) : nil;

    NSSize textSz = NSZeroSize;
    NSDictionary *attrs = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: fg };
    if (title.length > 0) {
        textSz = [title sizeWithAttributes:attrs];
    }
    CGFloat symW = sym ? sym.size.width : 0.0;
    CGFloat symH = sym ? sym.size.height : 0.0;
    CGFloat gap = (sym && title.length > 0) ? 6.0 : 0.0;
    CGFloat totalW = symW + gap + textSz.width;
    CGFloat startX = (r.size.width - totalW) * 0.5;

    if (sym) {
        NSRect sRect = NSMakeRect(round(startX), round((r.size.height - symH) * 0.5), symW, symH);
        [sym drawInRect:sRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
        startX += symW + gap;
    }
    if (title.length > 0) {
        CGFloat ty = round((r.size.height - textSz.height) * 0.5) - 0.5;
        [title drawAtPoint:NSMakePoint(round(startX), ty) withAttributes:attrs];
    }
}
@end

/* Borderless Sliding Segmented Switcher (with spring pill animation!) */
@interface BldSlidingSegmentedControl : NSControl
@property (nonatomic, copy) NSArray<NSString *> *segments;
@property (nonatomic, copy, nullable) NSArray<NSString *> *symbols;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, assign) CGFloat pillPos;
@property (nonatomic, assign) CGFloat pillVel;
@property (nonatomic, assign) NSInteger hoveredIndex;
@property (nonatomic, assign) CGFloat segFontSize;
- (instancetype)initWithSegments:(NSArray<NSString *> *)segs symbols:(NSArray<NSString *> * _Nullable)syms;
- (void)setSelectedIndex:(NSInteger)idx animated:(BOOL)animated;
- (BOOL)stepAnimation:(double)dt;
- (void)setTitle:(NSString *)title forSegment:(NSInteger)idx;
@end

@implementation BldSlidingSegmentedControl
- (instancetype)initWithSegments:(NSArray<NSString *> *)segs symbols:(NSArray<NSString *> * _Nullable)syms {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _segments = [segs copy];
    _symbols = [syms copy];
    _selectedIndex = 0;
    _pillPos = 0.0;
    _pillVel = 0.0;
    _hoveredIndex = -1;
    _segFontSize = 12.0;
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilityTabGroupRole];
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)setTitle:(NSString *)title forSegment:(NSInteger)idx {
    if (idx < 0 || idx >= (NSInteger)_segments.count) return;
    NSMutableArray<NSString *> *m = [_segments mutableCopy];
    m[(NSUInteger)idx] = title ?: @"";
    _segments = m;
    [self setNeedsDisplay:YES];
}

- (void)setSelectedIndex:(NSInteger)idx animated:(BOOL)animated {
    if (_segments.count == 0) return;
    NSInteger clamped = MAX(0, MIN((NSInteger)_segments.count - 1, idx));
    _selectedIndex = clamped;
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (!animated || reduce) {
        _pillPos = (CGFloat)clamped;
        _pillVel = 0.0;
    }
    [self setNeedsDisplay:YES];
}

- (BOOL)stepAnimation:(double)dt {
    CGFloat goal = (CGFloat)_selectedIndex;
    CGFloat d = goal - _pillPos;
    if (fabs(d) < 0.002 && fabs(_pillVel) < 0.01) {
        if (_pillPos != goal) {
            _pillPos = goal;
            _pillVel = 0.0;
            [self setNeedsDisplay:YES];
        }
        return NO;
    }
    /* Crisp pillSlide spring */
    CGFloat a = 260.0 * d - 24.0 * _pillVel;
    _pillVel += a * (CGFloat)dt;
    _pillPos += _pillVel * (CGFloat)dt;
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}

- (NSInteger)indexAtPoint:(NSPoint)pt {
    if (_segments.count == 0) return -1;
    CGFloat segW = (self.bounds.size.width - 6.0) / (CGFloat)_segments.count;
    if (segW <= 0) return -1;
    NSInteger idx = (NSInteger)floor((pt.x - 3.0) / segW);
    if (idx < 0 || idx >= (NSInteger)_segments.count) return -1;
    return idx;
}

- (void)mouseMoved:(NSEvent *)event {
    NSInteger idx = [self indexAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (idx != _hoveredIndex) { _hoveredIndex = idx; [self setNeedsDisplay:YES]; }
}
- (void)mouseExited:(NSEvent *)event { (void)event; _hoveredIndex = -1; [self setNeedsDisplay:YES]; }

- (void)mouseDown:(NSEvent *)event {
    NSInteger idx = [self indexAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (idx >= 0 && idx != _selectedIndex) {
        [self setSelectedIndex:idx animated:YES];
        if (self.target && self.action) {
            [NSApp sendAction:self.action to:self.target from:self];
        }
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    CGFloat outerR = 9.0;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:r xRadius:outerR yRadius:outerR];
    [COL_BG_TILE setFill];
    [track fill];
    draw_top_specular_rim(r, outerR, 0.055);

    if (_segments.count == 0) return;
    CGFloat pad = 3.0;
    CGFloat segW = (r.size.width - pad * 2.0) / (CGFloat)_segments.count;
    CGFloat innerH = r.size.height - pad * 2.0;
    CGFloat innerR = 6.5;

    /* Sliding active pill (#513339 with subtle crimson sheen + top specular) */
    CGFloat px = pad + _pillPos * segW;
    NSRect pillRect = NSMakeRect(px, pad, segW, innerH);
    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:pillRect xRadius:innerR yRadius:innerR];
    NSGradient *pg = [[NSGradient alloc] initWithStartingColor:bld_color_hex(0x613940, 0.96)
                                                   endingColor:bld_color_hex(0x45282e, 0.96)];
    [pg drawInBezierPath:pill angle:90.0];
    draw_top_specular_rim(pillRect, innerR, 0.19);

    for (NSUInteger i = 0; i < _segments.count; i++) {
        NSRect sr = NSMakeRect(pad + i * segW, pad, segW, innerH);
        BOOL active = ((NSInteger)i == _selectedIndex);
        BOOL hov = ((NSInteger)i == _hoveredIndex && !active);
        NSColor *fg = active ? COL_TEXT_PRIMARY : (hov ? COL_TEXT_BODY_SOFT : COL_TEXT_TERTIARY);
        NSFont *font = [NSFont systemFontOfSize:_segFontSize weight:(active ? NSFontWeightSemibold : NSFontWeightMedium)];
        NSString *t = _segments[i];
        NSString *symName = (i < _symbols.count) ? _symbols[i] : nil;
        NSImage *sym = (symName.length > 0) ? bld_symbol(symName, _segFontSize, active ? NSFontWeightSemibold : NSFontWeightMedium, fg) : nil;

        NSDictionary *attrs = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: fg };
        NSSize ts = [t sizeWithAttributes:attrs];
        CGFloat sw = sym ? sym.size.width : 0.0;
        CGFloat sh = sym ? sym.size.height : 0.0;
        CGFloat gap = (sym && t.length > 0) ? 4.5 : 0.0;
        CGFloat tot = sw + gap + ts.width;
        CGFloat x = sr.origin.x + (sr.size.width - tot) * 0.5;
        if (sym) {
            [sym drawInRect:NSMakeRect(round(x), round(sr.origin.y + (sr.size.height - sh) * 0.5), sw, sh)
                   fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
            x += sw + gap;
        }
        [t drawAtPoint:NSMakePoint(round(x), round(sr.origin.y + (sr.size.height - ts.height) * 0.5) - 0.5) withAttributes:attrs];
    }
}
@end

/* Sleek Borderless Format Selector Button (triggers grouped NSMenu) */
@interface BldFormatButton : NSButton
@property (nonatomic, copy) NSString *formatTitle;
@property (nonatomic, copy) NSString *shortcutChip;
@property (nonatomic, strong, nullable) NSMenu *dropdownMenu;
@property (nonatomic, assign) BOOL hovered;
@end

@implementation BldFormatButton
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _formatTitle = @"ZIP";
    _shortcutChip = @"⌃⇧Z";
    self.bordered = NO;
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilityPopUpButtonRole];
    [self setAccessibilityLabel:@"Archive format"];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; _hovered = NO;  [self setNeedsDisplay:YES]; }
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (!_dropdownMenu) return;
    [_dropdownMenu popUpMenuPositioningItem:_dropdownMenu.highlightedItem
                                 atLocation:NSMakePoint(0, self.bounds.size.height + 4.0)
                                     inView:self];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:9.0 yRadius:9.0];
    [(_hovered ? COL_BG_HOVER : COL_BG_ELEVATED) setFill];
    [path fill];
    draw_top_specular_rim(r, 9.0, _hovered ? 0.14 : 0.09);

    CGFloat x = 12.0;
    NSImage *icon = bld_symbol(@"archivebox", 13.5, NSFontWeightMedium, COL_ACCENT_TEXT);
    if (icon) {
        [icon drawInRect:NSMakeRect(x, round((r.size.height - icon.size.height) * 0.5), icon.size.width, icon.size.height)
                fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
        x += icon.size.width + 8.0;
    }

    NSDictionary *tAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: COL_TEXT_PRIMARY
    };
    NSSize ts = [_formatTitle sizeWithAttributes:tAttrs];
    [_formatTitle drawAtPoint:NSMakePoint(x, round((r.size.height - ts.height) * 0.5) - 0.5) withAttributes:tAttrs];

    NSImage *chev = bld_symbol(@"chevron.up.chevron.down", 12.0, NSFontWeightSemibold, COL_TEXT_TERTIARY);
    CGFloat rightX = r.size.width - 11.0;
    if (chev) {
        rightX -= chev.size.width;
        [chev drawInRect:NSMakeRect(rightX, round((r.size.height - chev.size.height) * 0.5), chev.size.width, chev.size.height)
                fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
        rightX -= 10.0;
    }

    if (_shortcutChip.length > 0) {
        NSDictionary *cAttrs = @{
            NSFontAttributeName: mono_font(12.0, NSFontWeightRegular),
            NSForegroundColorAttributeName: COL_TEXT_TERTIARY
        };
        NSSize cs = [_shortcutChip sizeWithAttributes:cAttrs];
        CGFloat chipW = cs.width + 10.0;
        CGFloat chipH = 20.0;
        NSRect chipR = NSMakeRect(rightX - chipW, round((r.size.height - chipH) * 0.5), chipW, chipH);
        NSBezierPath *cp = [NSBezierPath bezierPathWithRoundedRect:chipR xRadius:5.0 yRadius:5.0];
        [bld_color_hex(0x0f0b0d, 0.85) setFill];
        [cp fill];
        [_shortcutChip drawAtPoint:NSMakePoint(chipR.origin.x + 5.0, chipR.origin.y + round((chipH - cs.height) * 0.5) - 0.5) withAttributes:cAttrs];
    }
}
@end

/* Hardware-Grade Milled Tactile Slider (6 aligned detents + haptic snap!) */
@interface BldTactileSlider : NSControl
@property (nonatomic, assign) NSInteger stopValue;
@property (nonatomic, assign) CGFloat thumbPos;
@property (nonatomic, assign) CGFloat thumbVel;
@property (nonatomic, assign) CGFloat padX;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) BOOL snapFlash;
- (void)setStopValue:(NSInteger)v animated:(BOOL)animated;
- (BOOL)stepAnimation:(double)dt;
- (CGFloat)xForStop:(CGFloat)stop;
@end

@implementation BldTactileSlider
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _stopValue = 3;
    _thumbPos = 3.0;
    _padX = 24.0;
    self.enabled = YES;
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilitySliderRole];
    [self setAccessibilityLabel:@"Compression level"];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (CGFloat)xForStop:(CGFloat)stop {
    CGFloat usable = MAX(10.0, self.bounds.size.width - _padX * 2.0);
    return _padX + (stop / 5.0) * usable;
}

- (void)setStopValue:(NSInteger)v animated:(BOOL)animated {
    NSInteger clamped = MAX(0, MIN(5, v));
    if (clamped != _stopValue && animated) {
        [[NSHapticFeedbackManager defaultPerformer]
            performFeedbackPattern:NSHapticFeedbackPatternAlignment
                   performanceTime:NSHapticFeedbackPerformanceTimeNow];
    }
    _stopValue = clamped;
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (!animated || reduce) {
        _thumbPos = (CGFloat)clamped;
        _thumbVel = 0.0;
    }
    [self setNeedsDisplay:YES];
}

- (BOOL)stepAnimation:(double)dt {
    CGFloat goal = (CGFloat)_stopValue;
    CGFloat d = goal - _thumbPos;
    if (fabs(d) < 0.002 && fabs(_thumbVel) < 0.01) {
        if (_thumbPos != goal) {
            _thumbPos = goal;
            _thumbVel = 0.0;
            [self setNeedsDisplay:YES];
        }
        return NO;
    }
    CGFloat a = 290.0 * d - 25.0 * _thumbVel;
    _thumbVel += a * (CGFloat)dt;
    _thumbPos += _thumbVel * (CGFloat)dt;
    [self setNeedsDisplay:YES];
    return YES;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; _hovered = NO;  [self setNeedsDisplay:YES]; }

- (NSInteger)nearestStopForX:(CGFloat)x {
    CGFloat usable = MAX(10.0, self.bounds.size.width - _padX * 2.0);
    CGFloat frac = fmax(0.0, fmin(1.0, (x - _padX) / usable));
    return (NSInteger)llround(frac * 5.0);
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    if (event.clickCount == 2) {
        if (_stopValue != 3) {
            [self setStopValue:3 animated:YES];
            if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
        }
        return;
    }
    _dragging = YES;
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger s = [self nearestStopForX:pt.x];
    if (s != _stopValue) {
        [self setStopValue:s animated:YES];
        if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
    }
    while (YES) {
        NSEvent *next = [self.window nextEventMatchingMask:(NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDragged)];
        NSPoint p = [self convertPoint:next.locationInWindow fromView:nil];
        NSInteger ns = [self nearestStopForX:p.x];
        if (ns != _stopValue) {
            [self setStopValue:ns animated:YES];
            if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
        }
        if (next.type == NSEventTypeLeftMouseUp) {
            _dragging = NO;
            [self setNeedsDisplay:YES];
            break;
        }
    }
}

- (void)keyDown:(NSEvent *)event {
    if (!self.enabled) return;
    NSString *chars = event.charactersIgnoringModifiers;
    if (chars.length == 0) return;
    unichar c = [chars characterAtIndex:0];
    if (c == NSLeftArrowFunctionKey && _stopValue > 0) {
        [self setStopValue:_stopValue - 1 animated:YES];
        if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
    } else if (c == NSRightArrowFunctionKey && _stopValue < 5) {
        [self setStopValue:_stopValue + 1 animated:YES];
        if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
    } else {
        [super keyDown:event];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGFloat cy = self.bounds.size.height * 0.5;
    CGFloat x0 = [self xForStop:0.0];
    CGFloat x1 = [self xForStop:5.0];
    CGFloat trackH = 6.0;
    NSRect trackRect = NSMakeRect(x0 - 4.0, cy - trackH * 0.5, (x1 - x0) + 8.0, trackH);
    NSBezierPath *trackPath = [NSBezierPath bezierPathWithRoundedRect:trackRect xRadius:3.0 yRadius:3.0];

    /* Milled recessed obsidian groove */
    [bld_color_hex(0x0a0708, 1.0) setFill];
    [trackPath fill];
    /* Inner bottom highlight lip */
    NSBezierPath *lip = [NSBezierPath bezierPath];
    [lip moveToPoint:NSMakePoint(trackRect.origin.x + 3.0, NSMaxY(trackRect) + 0.5)];
    [lip lineToPoint:NSMakePoint(NSMaxX(trackRect) - 3.0, NSMaxY(trackRect) + 0.5)];
    lip.lineWidth = 0.75;
    [[NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.90 alpha:0.08] setStroke];
    [lip stroke];

    /* Active crimson fill gradient (#b81128 -> #ff6870) */
    CGFloat tx = [self xForStop:fmax(0.0, fmin(5.0, _thumbPos))];
    CGFloat fillW = MAX(0.0, tx - (x0 - 4.0));
    if (fillW > 2.0 && self.enabled) {
        NSRect fillRect = NSMakeRect(x0 - 4.0, cy - trackH * 0.5, fillW, trackH);
        NSBezierPath *fp = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:3.0 yRadius:3.0];
        NSGradient *fg = [[NSGradient alloc] initWithStartingColor:COL_ACCENT_RICH endingColor:COL_ACCENT_BRIGHT];
        [fg drawInBezierPath:fp angle:0.0];
    }

    /* Groove-etched vertical detent notches aligned strictly with stop labels */
    for (NSInteger i = 0; i <= 5; i++) {
        CGFloat nx = [self xForStop:(CGFloat)i];
        BOOL passed = self.enabled && ((CGFloat)i <= _thumbPos + 0.05);
        NSRect notch = NSMakeRect(round(nx) - 0.75, cy - 5.0, 1.5, 10.0);
        [(passed ? bld_color_hex(0xffb5ba, 0.55) : bld_color_hex(0x6e5d62, 0.55)) setFill];
        NSRectFill(notch);
    }

    /* Sculpted anodized thumb with top rim sheen + ambient crimson drop shadow */
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGFloat thumbW = _dragging ? 18.0 : 16.0;
    CGFloat thumbH = _dragging ? 20.0 : 18.0;
    NSRect tr = NSMakeRect(tx - thumbW * 0.5, cy - thumbH * 0.5, thumbW, thumbH);
    NSBezierPath *tp = [NSBezierPath bezierPathWithRoundedRect:tr xRadius:thumbW * 0.44 yRadius:thumbW * 0.44];

    if (self.enabled && ctx) {
        CGContextSaveGState(ctx);
        CGColorRef glow = CGColorCreateSRGB(0.90, 0.11, 0.21, _dragging || _hovered ? 0.58 : 0.34);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0, -1.5), _dragging ? 11.0 : 7.0, glow);
        CGColorRelease(glow);
        [bld_color_hex(0x1f171a, 1.0) setFill];
        [tp fill];
        CGContextRestoreGState(ctx);
    }

    NSColor *tTop = self.enabled ? bld_color_hex(0xfbf2ed, 1.0) : bld_color_hex(0x7c6f73, 1.0);
    NSColor *tBot = self.enabled ? bld_color_hex(0xcab9b3, 1.0) : bld_color_hex(0x5b4f53, 1.0);
    NSGradient *tg = [[NSGradient alloc] initWithStartingColor:tTop endingColor:tBot];
    [tg drawInBezierPath:tp angle:90.0];
    draw_top_specular_rim(tr, thumbW * 0.44, 0.55);

    /* Center razor-thin crimson indicator groove */
    NSRect ind = NSMakeRect(tx - 1.0, cy - 4.5, 2.0, 9.0);
    [(self.enabled ? COL_ACCENT_DOT : bld_color_hex(0x504448, 0.9)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:ind xRadius:1.0 yRadius:1.0] fill];
}
@end

/* Bottom-Lit Sleek Input Well (NO harsh boxy outlines!) */
@interface BldUnderlineField : NSView
@property (nonatomic, strong) NSTextField *input;
@property (nonatomic, assign) BOOL focused;
@property (nonatomic, assign) NSInteger state; /* 0 = normal, 1 = warn, 2 = error */
@property (nonatomic, assign) BOOL enabled;
- (instancetype)initSecure:(BOOL)secure placeholder:(NSString *)ph mono:(BOOL)isMono;
- (void)refreshPlaceholder:(NSString *)ph mono:(BOOL)isMono;
@end

@implementation BldUnderlineField
- (instancetype)initSecure:(BOOL)secure placeholder:(NSString *)ph mono:(BOOL)isMono {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _enabled = YES;
    self.wantsLayer = YES;
    NSTextField *tf = secure ? [[NSSecureTextField alloc] initWithFrame:NSZeroRect] : [[NSTextField alloc] initWithFrame:NSZeroRect];
    tf.bordered = NO;
    tf.bezeled = NO;
    tf.drawsBackground = NO;
    tf.focusRingType = NSFocusRingTypeNone;
    tf.font = isMono ? mono_font(12.5, NSFontWeightRegular) : [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
    tf.textColor = COL_TEXT_PRIMARY;
    [self addSubview:tf];
    _input = tf;
    [self refreshPlaceholder:ph mono:isMono];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)refreshPlaceholder:(NSString *)ph mono:(BOOL)isMono {
    _input.placeholderAttributedString = [[NSAttributedString alloc] initWithString:(ph ?: @"")
                                                                         attributes:@{
        NSForegroundColorAttributeName: bld_color_hex(0x88767c, 1.0),
        NSFontAttributeName: isMono ? mono_font(12.0, NSFontWeightRegular) : [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular]
    }];
}
- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    _input.enabled = enabled;
    _input.textColor = enabled ? COL_TEXT_PRIMARY : COL_TEXT_DISABLED;
    [self setNeedsDisplay:YES];
}
- (void)setFocused:(BOOL)focused { _focused = focused; [self setNeedsDisplay:YES]; }
- (void)setState:(NSInteger)state { _state = state; [self setNeedsDisplay:YES]; }
- (void)layout {
    [super layout];
    _input.frame = NSMakeRect(10.0, round((self.bounds.size.height - 19.0) * 0.5) - 0.5, MAX(10.0, self.bounds.size.width - 20.0), 19.0);
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7.0 yRadius:7.0];
    NSColor *fill = _enabled ? (_focused ? bld_color_hex(0x161013, 0.96) : bld_color_hex(0x0d090b, 0.92)) : bld_color_hex(0x0f0b0d, 0.55);
    [fill setFill];
    [bg fill];

    /* Bottom-lit hairline only — brightens to luminous crimson on focus! */
    NSColor *lineCol = COL_HAIRLINE_STRONG;
    CGFloat lineH = 1.0;
    if (_state == 2) {
        lineCol = COL_ERROR;
        lineH = 1.5;
    } else if (_state == 1) {
        lineCol = COL_WARNING;
        lineH = 1.5;
    } else if (_focused && _enabled) {
        lineCol = COL_FOCUS_RIM;
        lineH = 1.5;
    } else if (!_enabled) {
        lineCol = [NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.90 alpha:0.04];
    }
    if ((_focused || _state > 0) && _enabled) {
        [[lineCol colorWithAlphaComponent:0.18] setFill];
        NSRectFill(NSMakeRect(8.0, r.size.height - 3.5, MAX(0.0, r.size.width - 16.0), 3.0));
    }
    [lineCol setFill];
    NSRectFill(NSMakeRect(6.0, r.size.height - lineH, MAX(0.0, r.size.width - 12.0), lineH));
}
@end

/* Custom Anodized Crimson Checkbox (clearly readable even when disabled!) */
@interface BldCheckbox : NSButton
@property (nonatomic, assign) BOOL hovered;
- (instancetype)initWithTitle:(NSString *)title checked:(BOOL)on target:(id)target action:(SEL)sel tooltip:(NSString *)tip;
@end

@implementation BldCheckbox
- (instancetype)initWithTitle:(NSString *)title checked:(BOOL)on target:(id)target action:(SEL)sel tooltip:(NSString *)tip {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.title = title;
    self.target = target;
    self.action = sel;
    self.toolTip = tip;
    self.bordered = NO;
    self.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilityCheckBoxRole];
    [self setAccessibilityLabel:title];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; _hovered = NO;  [self setNeedsDisplay:YES]; }
- (void)setEnabled:(BOOL)enabled { [super setEnabled:enabled]; [self setNeedsDisplay:YES]; }
- (void)setState:(NSControlStateValue)state { [super setState:state]; [self setNeedsDisplay:YES]; }
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (!self.enabled) return;
    self.state = (self.state == NSControlStateValueOn) ? NSControlStateValueOff : NSControlStateValueOn;
    if (self.target && self.action) [NSApp sendAction:self.action to:self.target from:self];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGFloat box = 16.0;
    CGFloat by = round((self.bounds.size.height - box) * 0.5);
    NSRect br = NSMakeRect(1.0, by, box, box);
    NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:br xRadius:4.5 yRadius:4.5];
    BOOL checked = (self.state == NSControlStateValueOn);

    if (checked && self.enabled) {
        NSGradient *cg = [[NSGradient alloc] initWithStartingColor:COL_ACCENT_TOP endingColor:COL_ACCENT_BOT];
        [cg drawInBezierPath:bp angle:90.0];
        draw_top_specular_rim(br, 4.5, 0.32);

        NSBezierPath *tick = [NSBezierPath bezierPath];
        [tick moveToPoint:NSMakePoint(br.origin.x + 4.0, br.origin.y + 8.3)];
        [tick lineToPoint:NSMakePoint(br.origin.x + 7.0, br.origin.y + 11.4)];
        [tick lineToPoint:NSMakePoint(br.origin.x + 12.2, br.origin.y + 5.1)];
        tick.lineWidth = 2.0;
        tick.lineCapStyle = NSLineCapStyleRound;
        tick.lineJoinStyle = NSLineJoinStyleRound;
        [COL_TEXT_ON_ACCENT setStroke];
        [tick stroke];
    } else {
        [(self.enabled ? (_hovered ? bld_color_hex(0x281e22, 1.0) : bld_color_hex(0x1b1417, 1.0)) : bld_color_hex(0x151012, 0.72)) setFill];
        [bp fill];
        [(self.enabled ? (_hovered ? bld_color_hex(0xff7579, 0.55) : [NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.90 alpha:0.22]) : [NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.90 alpha:0.12]) setStroke];
        bp.lineWidth = 1.0;
        [bp stroke];
    }

    NSColor *fg = self.enabled ? (_hovered ? COL_TEXT_PRIMARY : COL_TEXT_BODY_SOFT) : COL_TEXT_DISABLED;
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: fg
    };
    NSSize ts = [self.title sizeWithAttributes:attrs];
    [self.title drawAtPoint:NSMakePoint(box + 10.0, round((self.bounds.size.height - ts.height) * 0.5) - 0.5) withAttributes:attrs];
}
@end

/* Sculpted Dark-Glass Drop Vessel with Magnetic Pointer Bloom & Staged Mini-Bar */
@interface BldDropVesselView : NSView
@property (nonatomic, assign) BOOL dragActive;
@property (nonatomic, assign) BOOL pointerInside;
@property (nonatomic, assign) NSPoint pointerPt;
@property (nonatomic, assign) CGFloat hoverGlow;
@property (nonatomic, assign) BOOL hasFiles;
@property (nonatomic, assign) uint64_t displayBytes;
@property (nonatomic, assign) double shownBytes;
@property (nonatomic, copy) NSString *formatExt;
@property (nonatomic, copy) NSString *subText;
@property (nonatomic, copy) NSArray<NSDictionary *> *segments; /* {name, bytes, incompressible} */
@property (nonatomic, assign) NSInteger hoveredSeg;
@property (nonatomic, copy) void (^onClick)(void);
- (BOOL)stepAnimation:(double)dt;
@end

@implementation BldDropVesselView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _formatExt = @".zip";
    _subText = @"or drop an archive to browse · Click to choose";
    _hoveredSeg = -1;
    _pointerPt = NSMakePoint(180, 50);
    self.wantsLayer = YES;
    [self setAccessibilityRole:NSAccessibilityGroupRole];
    [self setAccessibilityLabel:@"Drop files or folders to compress, or drop an archive to browse"];
    return self;
}
- (BOOL)isFlipped { return YES; }

- (BOOL)stepAnimation:(double)dt {
    BOOL dirty = NO;
    CGFloat targetGlow = (_dragActive ? 1.0 : (_pointerInside ? 0.55 : 0.0));
    CGFloat dg = targetGlow - _hoverGlow;
    if (fabs(dg) > 0.004) {
        BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
        CGFloat k = reduce ? 1.0 : (CGFloat)(1.0 - exp(-dt * 9.0));
        _hoverGlow += dg * k;
        dirty = YES;
    } else if (_hoverGlow != targetGlow) {
        _hoverGlow = targetGlow;
        dirty = YES;
    }
    double db = (double)_displayBytes - _shownBytes;
    if (fabs(db) > 0.5) {
        BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
        double k = reduce ? 1.0 : (1.0 - exp(-dt * 8.0));
        _shownBytes += db * k;
        dirty = YES;
    } else if (_shownBytes != (double)_displayBytes) {
        _shownBytes = (double)_displayBytes;
        dirty = YES;
    }
    if (dirty) [self setNeedsDisplay:YES];
    return dirty;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}

- (NSRect)miniBarRect {
    return NSMakeRect(16.0, self.bounds.size.height - 22.0, MAX(40.0, self.bounds.size.width - 32.0), 10.0);
}

- (NSInteger)segmentAtPoint:(NSPoint)pt {
    if (!_hasFiles || _segments.count == 0) return -1;
    NSRect bar = NSInsetRect([self miniBarRect], 0, -6.0);
    if (!NSPointInRect(pt, bar)) return -1;
    uint64_t total = 0;
    for (NSDictionary *d in _segments) total += [d[@"bytes"] unsignedLongLongValue];
    if (total == 0) return -1;
    CGFloat x = bar.origin.x;
    CGFloat gap = 2.0;
    CGFloat usable = bar.size.width - gap * (CGFloat)(MAX(1, (NSInteger)_segments.count) - 1);
    for (NSUInteger i = 0; i < _segments.count; i++) {
        uint64_t b = [_segments[i][@"bytes"] unsignedLongLongValue];
        CGFloat sw = MAX(4.0, usable * ((CGFloat)b / (CGFloat)total));
        if (pt.x >= x && pt.x <= x + sw) return (NSInteger)i;
        x += sw + gap;
    }
    return -1;
}

- (void)mouseEntered:(NSEvent *)event {
    _pointerInside = YES;
    _pointerPt = [self convertPoint:event.locationInWindow fromView:nil];
    [self setNeedsDisplay:YES];
}
- (void)mouseMoved:(NSEvent *)event {
    _pointerPt = [self convertPoint:event.locationInWindow fromView:nil];
    _hoveredSeg = [self segmentAtPoint:_pointerPt];
    [self setNeedsDisplay:YES];
}
- (void)mouseExited:(NSEvent *)event {
    (void)event;
    _pointerInside = NO;
    _hoveredSeg = -1;
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (_onClick && !_hasFiles) _onClick();
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    CGFloat rad = 14.0;
    NSBezierPath *vessel = [NSBezierPath bezierPathWithRoundedRect:r xRadius:rad yRadius:rad];

    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    [vessel addClip];

    /* Dark sculpted obsidian glass interior (ZERO dashed border!) */
    NSColor *topC = _dragActive ? bld_color_hex(0x280d14, 0.96) : bld_color_hex(0x181114, 0.92);
    NSColor *botC = _dragActive ? bld_color_hex(0x13070a, 0.98) : bld_color_hex(0x0c090b, 0.96);
    NSGradient *bg = [[NSGradient alloc] initWithStartingColor:topC endingColor:botC];
    [bg drawInRect:r angle:90.0];

    /* Top crimson atmospheric spotlight inside glass vessel (pin1_bento / pin5_fintech vibe!) */
    CGPoint spotCenter = CGPointMake(r.size.width * 0.5, 0.0);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat spotAlpha = _dragActive ? 0.34 : (_hasFiles ? 0.24 : 0.16 + 0.08 * _hoverGlow);
    CGFloat spotCols[8] = { 0.88, 0.10, 0.20, spotAlpha, 0.05, 0.02, 0.03, 0.0 };
    CGGradientRef sg = CGGradientCreateWithColorComponents(cs, spotCols, NULL, 2);
    CGContextDrawRadialGradient(ctx, sg, spotCenter, 0, spotCenter, MAX(r.size.width * 0.65, 130.0), 0);
    CGGradientRelease(sg);

    /* Magnetic pointer-reactive bloom on hover / drag-over */
    if (_hoverGlow > 0.01) {
        CGFloat pa = (_dragActive ? 0.32 : 0.16) * _hoverGlow;
        CGFloat pCols[8] = { 0.94, 0.16, 0.24, pa, 0.12, 0.02, 0.04, 0.0 };
        CGGradientRef pg = CGGradientCreateWithColorComponents(cs, pCols, NULL, 2);
        CGPoint pp = CGPointMake(_pointerPt.x, _pointerPt.y);
        CGContextDrawRadialGradient(ctx, pg, pp, 0, pp, _dragActive ? 150.0 : 115.0, 0);
        CGGradientRelease(pg);
    }
    CGColorSpaceRelease(cs);

    CGContextRestoreGState(ctx);

    /* Crisp top specular rim (brightens softly to rose-crimson on drag-over) */
    if (_dragActive) {
        [bld_color_hex(0xff6b78, 0.72) setStroke];
        vessel.lineWidth = 1.4;
        [vessel stroke];
    } else {
        draw_top_specular_rim(r, rad, _hasFiles ? 0.14 : (0.10 + 0.08 * _hoverGlow));
    }

    /* Subtle cursor-reactive dark-crimson liquid wake along bottom of glass vessel */
    if ((_hasFiles || _dragActive) && r.size.width > 40.0) {
        CGContextSaveGState(ctx);
        [vessel addClip];
        CGFloat baseY = r.size.height * (_dragActive ? 0.56 : 0.72);
        CGFloat px = fmax(0.0, fmin(r.size.width, _pointerPt.x));
        NSBezierPath *wave = [NSBezierPath bezierPath];
        [wave moveToPoint:NSMakePoint(0, r.size.height)];
        [wave lineToPoint:NSMakePoint(0, baseY)];
        NSInteger steps = 40;
        for (NSInteger i = 0; i <= steps; i++) {
            CGFloat x = (r.size.width * (CGFloat)i) / (CGFloat)steps;
            CGFloat dist = (x - px) / 72.0;
            CGFloat wake = -exp(-dist * dist * 0.8) * (1.0 - 0.5 * dist * dist) * (_dragActive ? 9.0 : (3.5 + 3.0 * _hoverGlow));
            CGFloat ripple = sin(x * 0.055) * 1.4;
            [wave lineToPoint:NSMakePoint(x, baseY + wake + ripple)];
        }
        [wave lineToPoint:NSMakePoint(r.size.width, r.size.height)];
        [wave closePath];
        NSGradient *wg = [[NSGradient alloc] initWithStartingColor:bld_color_hex(0xb81224, _dragActive ? 0.34 : 0.16)
                                                       endingColor:bld_color_hex(0x280409, _dragActive ? 0.42 : 0.22)];
        [wg drawInBezierPath:wave angle:90.0];
        CGContextRestoreGState(ctx);
    }

    /* Subtle format pill in top-right corner */
    NSString *ext = _formatExt ?: @".zip";
    NSDictionary *eAttrs = @{
        NSFontAttributeName: mono_font(12.0, NSFontWeightSemibold),
        NSForegroundColorAttributeName: COL_ACCENT_TEXT
    };
    NSSize es = [ext sizeWithAttributes:eAttrs];
    CGFloat pillW = es.width + 14.0;
    CGFloat pillH = 22.0;
    CGFloat clearOffset = _hasFiles ? 34.0 : 0.0;
    NSRect eRect = NSMakeRect(r.size.width - 14.0 - pillW - clearOffset, 12.0, pillW, pillH);
    NSBezierPath *ep = [NSBezierPath bezierPathWithRoundedRect:eRect xRadius:6.0 yRadius:6.0];
    [bld_color_hex(0x4a0410, 0.65) setFill];
    [ep fill];
    draw_top_specular_rim(eRect, 6.0, 0.18);
    [ext drawAtPoint:NSMakePoint(eRect.origin.x + 7.0, eRect.origin.y + round((pillH - es.height) * 0.5) - 0.5) withAttributes:eAttrs];

    if (!_hasFiles) {
        /* Empty state: glowing icon well + 16pt headline + 12pt hint (vertically centered!) */
        CGFloat wellSz = 40.0;
        CGFloat clusterH = wellSz + 7.0 + 20.0 + 2.0 + 16.0;
        CGFloat wy = round((r.size.height - clusterH) * 0.5);
        NSRect well = NSMakeRect(round((r.size.width - wellSz) * 0.5), wy, wellSz, wellSz);
        NSBezierPath *wp = [NSBezierPath bezierPathWithOvalInRect:well];
        NSGradient *wg = [[NSGradient alloc] initWithStartingColor:bld_color_hex(0x3a1019, 0.90) endingColor:bld_color_hex(0x1b0b0f, 0.90)];
        [wg drawInBezierPath:wp angle:90.0];
        draw_top_specular_rim(well, wellSz * 0.5, 0.25);

        NSImage *docSym = bld_symbol(@"arrow.down.doc", 19.0, NSFontWeightSemibold, _dragActive ? COL_MENISCUS : COL_ACCENT_TEXT);
        if (docSym) {
            [docSym drawInRect:NSMakeRect(well.origin.x + (wellSz - docSym.size.width) * 0.5,
                                          well.origin.y + (wellSz - docSym.size.height) * 0.5,
                                          docSym.size.width, docSym.size.height)
                      fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
        }

        NSString *head = _dragActive ? @"Release to stage or browse" : @"Drop files or folders";
        NSDictionary *hAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:16.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: COL_TEXT_PRIMARY
        };
        NSSize hs = [head sizeWithAttributes:hAttrs];
        [head drawAtPoint:NSMakePoint(round((r.size.width - hs.width) * 0.5), wy + wellSz + 7.0) withAttributes:hAttrs];

        NSDictionary *sAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: COL_TEXT_SECONDARY
        };
        NSSize ss = [_subText sizeWithAttributes:sAttrs];
        [_subText drawAtPoint:NSMakePoint(round((r.size.width - ss.width) * 0.5), wy + wellSz + 29.0) withAttributes:sAttrs];
    } else {
        /* Staged state: New York serif hero byte total + subtitle + Leech stacked mini-bar! */
        uint64_t showVal = (uint64_t)llround(fmax(0.0, _shownBytes));
        NSString *hero = format_bytes_str(showVal);
        NSDictionary *hAttrs = @{
            NSFontAttributeName: display_serif_tabular_font(32.0, NSFontWeightBold),
            NSForegroundColorAttributeName: COL_TEXT_PRIMARY
        };
        [hero drawAtPoint:NSMakePoint(16.0, 14.0) withAttributes:hAttrs];

        NSString *caption = _subText;
        if (_hoveredSeg >= 0 && _hoveredSeg < (NSInteger)_segments.count) {
            NSDictionary *seg = _segments[(NSUInteger)_hoveredSeg];
            uint64_t sb = [seg[@"bytes"] unsignedLongLongValue];
            uint64_t total = MAX(1ULL, _displayBytes);
            double pct = ((double)sb / (double)total) * 100.0;
            BOOL inc = [seg[@"incompressible"] boolValue];
            caption = [NSString stringWithFormat:@"%@ · %@ (%.0f%%) · %@",
                       seg[@"name"], format_bytes_str(sb), pct,
                       inc ? @"already compressed" : @"compressible"];
        }
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineBreakMode = NSLineBreakByTruncatingMiddle;
        NSDictionary *cAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: (_hoveredSeg >= 0 ? COL_TEXT_PRIMARY : COL_TEXT_SECONDARY),
            NSParagraphStyleAttributeName: ps
        };
        [caption drawInRect:NSMakeRect(16.0, 56.0, r.size.width - 32.0, 17.0) withAttributes:cAttrs];

        /* Stacked Leech-inspired crimson proportional mini-bar */
        NSRect bar = [self miniBarRect];
        NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:bar xRadius:5.0 yRadius:5.0];
        [bld_color_hex(0x0a0708, 0.9) setFill];
        [track fill];

        uint64_t total = 0;
        for (NSDictionary *d in _segments) total += [d[@"bytes"] unsignedLongLongValue];
        if (total > 0 && _segments.count > 0) {
            CGContextSaveGState(ctx);
            [track addClip];
            CGFloat x = bar.origin.x;
            CGFloat gap = 2.0;
            CGFloat usable = MAX(1.0, bar.size.width - gap * (CGFloat)(MAX(1, (NSInteger)_segments.count) - 1));
            for (NSUInteger i = 0; i < _segments.count; i++) {
                NSDictionary *d = _segments[i];
                uint64_t b = [d[@"bytes"] unsignedLongLongValue];
                BOOL inc = [d[@"incompressible"] boolValue];
                BOOL hov = ((NSInteger)i == _hoveredSeg);
                CGFloat sw = MAX(4.0, usable * ((CGFloat)b / (CGFloat)total));
                NSRect sr = NSMakeRect(x, bar.origin.y, sw, bar.size.height);
                NSColor *c0, *c1;
                if (inc) {
                    c0 = hov ? bld_color_hex(0x5a474c, 1.0) : bld_color_hex(0x3a2d31, 1.0);
                    c1 = hov ? bld_color_hex(0x3e2f34, 1.0) : bld_color_hex(0x251b1f, 1.0);
                } else {
                    CGFloat ramp = 1.0 - fmin(0.45, (CGFloat)i * 0.08);
                    c0 = hov ? COL_ACCENT_BRIGHT : bld_color_hex(0xe21e38, ramp);
                    c1 = hov ? COL_ACCENT_TOP : bld_color_hex(0x880b1d, ramp);
                }
                NSGradient *sg2 = [[NSGradient alloc] initWithStartingColor:c0 endingColor:c1];
                [sg2 drawInRect:sr angle:90.0];
                x += sw + gap;
            }
            CGContextRestoreGState(ctx);
        }
        draw_top_specular_rim(bar, 5.0, 0.14);
    }
}
@end

/* Sleek 8pt Obsidian-Crimson Ratio Tube (Browse Hero Band) */
@interface BldRatioTubeView : NSView
@property (nonatomic, assign) CGFloat packedFraction; /* 0..1 */
@property (nonatomic, assign) CGFloat shownFraction;
@property (nonatomic, assign) BOOL hasPackedData;
- (BOOL)stepAnimation:(double)dt;
@end

@implementation BldRatioTubeView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _packedFraction = 0.0;
    _shownFraction = 0.0;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)stepAnimation:(double)dt {
    CGFloat d = _packedFraction - _shownFraction;
    if (fabs(d) < 0.002) {
        if (_shownFraction != _packedFraction) { _shownFraction = _packedFraction; [self setNeedsDisplay:YES]; }
        return NO;
    }
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    _shownFraction += d * (reduce ? 1.0 : (CGFloat)(1.0 - exp(-dt * 8.0)));
    [self setNeedsDisplay:YES];
    return YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    CGFloat rad = r.size.height * 0.5;
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:r xRadius:rad yRadius:rad];
    [bld_color_hex(0x1b1417, 0.96) setFill];
    [track fill];

    CGFloat frac = fmax(0.0, fmin(1.0, _shownFraction));
    if (frac > 0.005) {
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(ctx);
        [track addClip];
        CGFloat fillW = MAX(r.size.height, r.size.width * frac);
        NSRect fr = NSMakeRect(0, 0, fillW, r.size.height);
        NSGradient *g = _hasPackedData
            ? [[NSGradient alloc] initWithStartingColor:COL_ACCENT_RICH endingColor:COL_ACCENT_BRIGHT]
            : [[NSGradient alloc] initWithStartingColor:bld_color_hex(0x6e2a34, 0.9) endingColor:bld_color_hex(0xc44854, 0.9)];
        [g drawInRect:fr angle:0.0];
        if (frac < 0.99) {
            /* Bright meniscus highlight lip where packed ends and saved space begins */
            [bld_color_hex(0xffb4a6, 0.85) setFill];
            NSRectFill(NSMakeRect(fillW - 2.0, 0, 2.0, r.size.height));
        }
        CGContextRestoreGState(ctx);
    }
    draw_top_specular_rim(r, rad, 0.12);
}
@end

/* Sleek Borderless Search Pill with SF Symbol magnifyingglass */
@interface BldSearchPillView : NSView
@property (nonatomic, strong) NSTextField *input;
@property (nonatomic, assign) BOOL focused;
@end

@implementation BldSearchPillView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.wantsLayer = YES;
    _input = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _input.bordered = NO;
    _input.bezeled = NO;
    _input.drawsBackground = NO;
    _input.focusRingType = NSFocusRingTypeNone;
    _input.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
    _input.textColor = COL_TEXT_PRIMARY;
    _input.placeholderAttributedString = [[NSAttributedString alloc] initWithString:@"Filter entries"
                                                                         attributes:@{
        NSForegroundColorAttributeName: COL_TEXT_TERTIARY,
        NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular]
    }];
    [self addSubview:_input];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)setFocused:(BOOL)focused { _focused = focused; [self setNeedsDisplay:YES]; }
- (void)layout {
    [super layout];
    _input.frame = NSMakeRect(30.0, round((self.bounds.size.height - 18.0) * 0.5) - 0.5, MAX(40.0, self.bounds.size.width - 68.0), 18.0);
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:9.0 yRadius:9.0];
    [(_focused ? bld_color_hex(0x1a1316, 0.98) : bld_color_hex(0x120e10, 0.95)) setFill];
    [p fill];
    if (_focused) {
        [bld_color_hex(0xff6b78, 0.65) setStroke];
        p.lineWidth = 1.1;
        [p stroke];
    } else {
        draw_top_specular_rim(r, 9.0, 0.08);
    }

    NSImage *mag = bld_symbol(@"magnifyingglass", 12.5, NSFontWeightMedium, _focused ? COL_ACCENT_TEXT : COL_TEXT_TERTIARY);
    if (mag) {
        [mag drawInRect:NSMakeRect(10.0, round((r.size.height - mag.size.height) * 0.5), mag.size.width, mag.size.height)
               fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
    }
    if (_input.stringValue.length == 0 && !_focused) {
        NSString *hint = @"⌘F";
        NSDictionary *ha = @{ NSFontAttributeName: mono_font(12.0, NSFontWeightRegular), NSForegroundColorAttributeName: COL_TEXT_DISABLED };
        NSSize hs = [hint sizeWithAttributes:ha];
        [hint drawAtPoint:NSMakePoint(r.size.width - hs.width - 10.0, round((r.size.height - hs.height) * 0.5) - 0.5) withAttributes:ha];
    }
}
@end

/* Borderless Notice Strip with 2px Left Crimson/Amber Spine */
@interface BldNoticeBannerView : NSView
@property (nonatomic, assign) BOOL isDanger;
@property (nonatomic, copy) NSString *text;
@end

@implementation BldNoticeBannerView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:r xRadius:7.0 yRadius:7.0];
    [(_isDanger ? bld_color_hex(0xd8152d, 0.11) : bld_color_hex(0xf5a524, 0.10)) setFill];
    [bg fill];
    /* Solid 2px left spine (zero 4-sided box outline!) */
    [(_isDanger ? COL_ACCENT_DOT : COL_WARNING) setFill];
    NSRectFill(NSMakeRect(0, 2.0, 2.5, MAX(0.0, r.size.height - 4.0)));

    NSImage *icon = bld_symbol(@"exclamationmark.triangle.fill", 13.0, NSFontWeightSemibold, _isDanger ? COL_ACCENT_TEXT : COL_WARNING);
    CGFloat x = 12.0;
    if (icon) {
        [icon drawInRect:NSMakeRect(x, round((r.size.height - icon.size.height) * 0.5), icon.size.width, icon.size.height)
                fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
        x += icon.size.width + 8.0;
    }
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: _isDanger ? bld_color_hex(0xff9297, 1.0) : COL_WARNING,
        NSParagraphStyleAttributeName: ps
    };
    [_text drawInRect:NSMakeRect(x, round((r.size.height - 16.0) * 0.5), MAX(20.0, r.size.width - x - 12.0), 16.0) withAttributes:attrs];
}
@end

/* Card-less Table Header Cell (12pt uppercase, zero vertical divider ticks!) */
@interface BldTableHeaderCell : NSTableHeaderCell
@end
@implementation BldTableHeaderCell
- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    (void)controlView;
    [bld_color_hex(0x0f0b0d, 0.96) setFill];
    NSRectFill(cellFrame);
    [COL_HAIRLINE setFill];
    NSRectFill(NSMakeRect(cellFrame.origin.x, NSMaxY(cellFrame) - 1.0, cellFrame.size.width, 1.0));

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    NSString *up = self.stringValue.uppercaseString ?: @"";
    BOOL rightAlign = ([up isEqualToString:@"SIZE"] || [up isEqualToString:@"PACKED"] || [up isEqualToString:@"RATIO"]);
    BOOL centerAlign = [up isEqualToString:@"FLAGS"];
    ps.alignment = rightAlign ? NSTextAlignmentRight : (centerAlign ? NSTextAlignmentCenter : NSTextAlignmentLeft);
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: COL_TEXT_TERTIARY,
        NSKernAttributeName: @(0.5),
        NSParagraphStyleAttributeName: ps
    };
    NSRect tr = NSInsetRect(cellFrame, 10.0, 0.0);
    NSSize ts = [up sizeWithAttributes:attrs];
    tr.origin.y = cellFrame.origin.y + round((cellFrame.size.height - ts.height) * 0.5) - 0.5;
    tr.size.height = ts.height;
    [up drawInRect:tr withAttributes:attrs];
}
@end

/* Card-less Browse Row View (2px crimson left spine for Zip-Slip + 2.5pt inline baseline bar!) */
@interface BldBrowseRowView : NSTableRowView
@property (nonatomic, assign) BOOL isUnsafe;
@property (nonatomic, assign) CGFloat sizeFraction; /* 0..1 relative to max entry */
@property (nonatomic, assign) BOOL hovered;
@end

@implementation BldBrowseRowView
- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    if (_isUnsafe) {
        [bld_color_hex(0xd8152d, 0.08) setFill];
        NSRectFill(r);
        [COL_ACCENT_DOT setFill];
        NSRectFill(NSMakeRect(0, 1.0, 2.5, MAX(0.0, r.size.height - 2.0)));
    } else if (_hovered) {
        [bld_color_hex(0x231a1e, 0.65) setFill];
        NSRectFill(r);
    } else {
        [NSColor.clearColor setFill];
        NSRectFill(r);
    }

    /* Inline 2.5pt Leech-style crimson proportional baseline bar */
    if (_sizeFraction > 0.005) {
        CGFloat barW = MAX(10.0, (r.size.width - 24.0) * fmin(1.0, _sizeFraction));
        NSRect br = NSMakeRect(12.0, r.size.height - 3.0, barW, 2.5);
        NSColor *bc = _isUnsafe ? bld_color_hex(0xff5c67, 0.85) : (self.selected ? bld_color_hex(0xff4654, 0.95) : bld_color_hex(0x9e3844, 0.55));
        [bc setFill];
        [[NSBezierPath bezierPathWithRoundedRect:br xRadius:1.25 yRadius:1.25] fill];
    }

    /* Whisper-quiet bottom separator */
    [bld_color_hex(0xffffff, 0.032) setFill];
    NSRectFill(NSMakeRect(12.0, r.size.height - 1.0, MAX(0.0, r.size.width - 24.0), 1.0));
}

- (void)drawSelectionInRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.selectionHighlightStyle == NSTableViewSelectionHighlightStyleNone) return;
    NSRect r = self.bounds;
    [bld_color_hex(0x51262e, 0.72) setFill];
    NSRectFill(r);
    [COL_ACCENT_DOT setFill];
    NSRectFill(NSMakeRect(0, 1.0, 2.5, MAX(0.0, r.size.height - 2.0)));
    if (_sizeFraction > 0.005) {
        CGFloat barW = MAX(10.0, (r.size.width - 24.0) * fmin(1.0, _sizeFraction));
        [bld_color_hex(0xff5260, 0.95) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(12.0, r.size.height - 3.0, barW, 2.5) xRadius:1.25 yRadius:1.25] fill];
    }
}
@end

/* Squarified Treemap Tile Model */
@interface BldTreemapTile : NSObject
@property (nonatomic, assign) NSRect rect;
@property (nonatomic, strong, nullable) BldBrowseEntry *entry;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) uint64_t bytes;
@property (nonatomic, assign) uint64_t packedBytes;
@property (nonatomic, assign) BOOL isUnsafe;
@property (nonatomic, assign) BOOL isOther;
@end
@implementation BldTreemapTile
@end

/* Leech-Style Selection Detail Card (bottom-right of Browse Map view) */
@interface BldTileDetailCard : NSView
@property (nonatomic, strong, nullable) BldBrowseEntry *entry;
@property (nonatomic, strong) BldActionButton *extractBtn;
@property (nonatomic, strong) BldActionButton *closeBtn;
@property (nonatomic, copy) void (^onExtract)(BldBrowseEntry *entry);
@property (nonatomic, copy) void (^onClose)(void);
@end

@implementation BldTileDetailCard
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.wantsLayer = YES;
    CGColorRef cardSh = CGColorCreateSRGB(0.0, 0.0, 0.0, 0.65);
    self.layer.shadowColor = cardSh;
    CGColorRelease(cardSh);
    self.layer.shadowOffset = CGSizeMake(0, -6.0);
    self.layer.shadowRadius = 18.0;
    self.layer.shadowOpacity = 1.0;

    _extractBtn = [[BldActionButton alloc] initWithTitle:@"Extract Selected"
                                                  symbol:@"tray.and.arrow.down"
                                                   style:BLD_BTN_PRIMARY
                                                  target:self
                                                  action:@selector(extractClicked:)];
    _extractBtn.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightSemibold];
    _extractBtn.symbolSize = 12.5;
    [self addSubview:_extractBtn];

    _closeBtn = [[BldActionButton alloc] initWithTitle:@"Close"
                                                symbol:nil
                                                 style:BLD_BTN_GHOST
                                                target:self
                                                action:@selector(closeClicked:)];
    _closeBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    [self addSubview:_closeBtn];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)setEntry:(BldBrowseEntry *)entry {
    _entry = entry;
    _extractBtn.enabled = (entry != nil && !entry.isUnsafe);
    _extractBtn.toolTip = (entry && entry.isUnsafe) ? @"Blocked: unsafe Zip-Slip traversal path" : @"Extract this entry";
    [self setNeedsDisplay:YES];
}
- (void)extractClicked:(id)sender { (void)sender; if (_entry && !_entry.isUnsafe && _onExtract) _onExtract(_entry); }
- (void)closeClicked:(id)sender   { (void)sender; if (_onClose) _onClose(); }
- (void)layout {
    [super layout];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    _closeBtn.frame = NSMakeRect(w - 14.0 - 58.0, h - 12.0 - 28.0, 58.0, 28.0);
    _extractBtn.frame = NSMakeRect(14.0, h - 12.0 - 28.0, w - 14.0 - 8.0 - 58.0 - 14.0, 28.0);
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect r = self.bounds;
    CGFloat rad = 13.0;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:r xRadius:rad yRadius:rad];
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:bld_color_hex(0x1b1215, 0.96)
                                                  endingColor:bld_color_hex(0x0f0a0c, 0.97)];
    [g drawInBezierPath:bg angle:90.0];
    draw_top_specular_rim(r, rad, 0.22);
    [(_entry.isUnsafe ? bld_color_hex(0xff5c67, 0.55) : [NSColor colorWithSRGBRed:1.0 green:0.92 blue:0.90 alpha:0.12]) setStroke];
    bg.lineWidth = 1.0;
    [bg stroke];

    if (!_entry) return;
    CGFloat pad = 14.0;
    CGFloat innerW = r.size.width - pad * 2.0;

    /* Badge (Zip Slip Blocked / AES-256 / ext) */
    NSString *badge = nil;
    NSColor *badgeFg = COL_TEXT_SECONDARY;
    NSColor *badgeBg = bld_color_hex(0xffffff, 0.06);
    if (_entry.isUnsafe) {
        badge = @"Zip Slip Blocked";
        badgeFg = COL_ACCENT_TEXT;
        badgeBg = bld_color_hex(0xd8152d, 0.20);
    } else if (_entry.isEncrypted) {
        badge = @"AES-256";
        badgeFg = COL_ENCRYPTED;
        badgeBg = bld_color_hex(0xff988a, 0.14);
    } else if (_entry.path.pathExtension.length > 0) {
        badge = _entry.path.pathExtension.uppercaseString;
        badgeFg = COL_TEXT_TERTIARY;
    } else if (_entry.isDir) {
        badge = @"DIR";
    }
    CGFloat badgeW = 0.0;
    if (badge.length > 0) {
        NSDictionary *ba = @{ NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: badgeFg };
        NSSize bs = [badge sizeWithAttributes:ba];
        badgeW = bs.width + 12.0;
        NSRect br = NSMakeRect(r.size.width - pad - badgeW, 13.0, badgeW, 20.0);
        NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:br xRadius:5.0 yRadius:5.0];
        [badgeBg setFill];
        [bp fill];
        [badge drawAtPoint:NSMakePoint(br.origin.x + 6.0, br.origin.y + round((20.0 - bs.height) * 0.5) - 0.5) withAttributes:ba];
    }

    /* Filename */
    NSMutableParagraphStyle *mps = [[NSMutableParagraphStyle alloc] init];
    mps.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSString *fname = _entry.path.lastPathComponent ?: _entry.path;
    NSDictionary *fa = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14.5 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: COL_TEXT_PRIMARY,
        NSParagraphStyleAttributeName: mps
    };
    CGFloat nameMaxW = innerW - (badgeW > 0 ? badgeW + 8.0 : 0.0);
    [fname drawInRect:NSMakeRect(pad, 13.0, MAX(40.0, nameMaxW), 20.0) withAttributes:fa];

    /* Full entry path (crisp mono 12pt) */
    NSDictionary *pa = @{
        NSFontAttributeName: mono_font(12.0, NSFontWeightRegular),
        NSForegroundColorAttributeName: COL_TEXT_TERTIARY,
        NSParagraphStyleAttributeName: mps
    };
    [_entry.path drawInRect:NSMakeRect(pad, 35.0, innerW, 16.0) withAttributes:pa];

    /* Big New York serif size + packed · ratio inline */
    NSString *szTxt = format_bytes_str((uint64_t)MAX(0, _entry.size));
    NSDictionary *sa = @{
        NSFontAttributeName: display_serif_tabular_font(26.0, NSFontWeightBold),
        NSForegroundColorAttributeName: COL_TEXT_PRIMARY
    };
    NSSize szS = [szTxt sizeWithAttributes:sa];
    [szTxt drawAtPoint:NSMakePoint(pad, 58.0) withAttributes:sa];

    if (_entry.packedSize > 0 && _entry.size > 0) {
        double pct = (1.0 - (double)_entry.packedSize / (double)_entry.size) * 100.0;
        NSString *pStr;
        if (fabs(pct) < 0.05) pStr = [NSString stringWithFormat:@"%@ · 0%%", format_bytes_str((uint64_t)_entry.packedSize)];
        else pStr = [NSString stringWithFormat:@"%@ · %.1f%%", format_bytes_str((uint64_t)_entry.packedSize), pct];
        NSColor *pc = (pct >= 50.0) ? bld_color_hex(0x6bdba0, 1.0) : ((pct < 0.0) ? COL_WARNING : COL_TEXT_SECONDARY);
        NSDictionary *ra = @{ NSFontAttributeName: tabular_sans_font(12.0, NSFontWeightMedium), NSForegroundColorAttributeName: pc };
        [pStr drawAtPoint:NSMakePoint(pad + szS.width + 10.0, 69.0) withAttributes:ra];
    }
}
@end

/* Transparent crisp Retina text overlay sitting right above the GPU blood tanks */
@class BldTreemapView;
@interface BldTreemapOverlayView : NSView
@property (nonatomic, weak) BldTreemapView *owner;
@end

/* Interactive GPU-Accelerated Leech Marbled Blood-Tank Treemap (`Map` mode!) */
@interface BldTreemapView : NSView
@property (nonatomic, strong, nullable) BldMetalContext *metalCtx;
@property (nonatomic, strong, nullable) CAMetalLayer *metalLayer;
@property (nonatomic, strong) BldTreemapOverlayView *labelOverlay;
@property (nonatomic, copy) NSArray<BldBrowseEntry *> *entries;
@property (nonatomic, strong) NSMutableArray<BldTreemapTile *> *tiles;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *hoverFracs;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *selectFracs;
@property (nonatomic, assign) NSInteger hoveredIndex;
@property (nonatomic, assign) NSInteger forcedHoverIndex;
@property (nonatomic, assign) BOOL inForcedHover;
@property (nonatomic, assign) NSPoint pointerPt;
@property (nonatomic, assign) float pointerVelX;
@property (nonatomic, assign) double lastPointerWallTime;
@property (nonatomic, assign) float shaderTime;
@property (nonatomic, copy, nullable) NSString *selectedPath;
@property (nonatomic, copy) void (^onSelectEntry)(BldBrowseEntry * _Nullable entry);
@property (nonatomic, copy) void (^onHoverEntry)(BldBrowseEntry * _Nullable entry);
- (instancetype)initWithFrame:(NSRect)frame metalContext:(BldMetalContext * _Nullable)ctx;
- (void)rebuildLayout;
- (BOOL)stepAnimation:(double)dt;
- (void)renderMetal;
- (CGImageRef)snapshotCGImageAtScale:(CGFloat)scale;
- (void)applyForcedHoverIndex:(NSInteger)idx;
- (void)applyForcedSelectIndex:(NSInteger)idx;
- (void)drawOverlayLabelsInBounds:(NSRect)bounds;
@end

@implementation BldTreemapOverlayView
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [_owner drawOverlayLabelsInBounds:self.bounds];
}
@end

@implementation BldTreemapView
- (instancetype)initWithFrame:(NSRect)frame metalContext:(BldMetalContext * _Nullable)ctx {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _metalCtx = ctx;
    _tiles = [NSMutableArray array];
    _hoverFracs = [NSMutableArray array];
    _selectFracs = [NSMutableArray array];
    _hoveredIndex = -1;
    _forcedHoverIndex = -1;
    _pointerPt = NSMakePoint(0, 0);
    self.wantsLayer = YES;
    self.layer = [CALayer layer];
    self.layer.cornerRadius = 12.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.layer.backgroundColor = bld_color_hex(0x090708, 0.96).CGColor;

    if (ctx.available && ctx.tileBloodPipeline) {
        CAMetalLayer *ml = [CAMetalLayer layer];
        ml.device = ctx.device;
        ml.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
        ml.framebufferOnly = NO;
        ml.opaque = NO;
        ml.contentsScale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
        ml.frame = self.bounds;
        ml.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [self.layer addSublayer:ml];
        _metalLayer = ml;
    }

    _labelOverlay = [[BldTreemapOverlayView alloc] initWithFrame:self.bounds];
    _labelOverlay.owner = self;
    _labelOverlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:_labelOverlay];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)layout {
    [super layout];
    CGFloat scale = self.window.backingScaleFactor ?: (NSScreen.mainScreen.backingScaleFactor ?: 2.0);
    if (_metalLayer) {
        _metalLayer.frame = self.bounds;
        _metalLayer.contentsScale = scale;
        _metalLayer.drawableSize = CGSizeMake(MAX(1.0, self.bounds.size.width * scale), MAX(1.0, self.bounds.size.height * scale));
    }
    _labelOverlay.frame = self.bounds;
    [self renderMetal];
}

- (void)setEntries:(NSArray<BldBrowseEntry *> *)entries {
    _entries = [entries copy];
    _hoveredIndex = (_forcedHoverIndex >= 0) ? _forcedHoverIndex : -1;
    [self rebuildLayout];
}

- (void)setFrame:(NSRect)frame {
    BOOL sizeChanged = !NSEqualSizes(self.frame.size, frame.size);
    [super setFrame:frame];
    if (sizeChanged) [self rebuildLayout];
}

- (void)squarifyItems:(NSArray<NSDictionary *> *)items inRect:(NSRect)rect outTiles:(NSMutableArray<BldTreemapTile *> *)out {
    if (items.count == 0 || rect.size.width < 2.0 || rect.size.height < 2.0) return;
    if (items.count == 1) {
        NSDictionary *d = items[0];
        BldTreemapTile *t = [[BldTreemapTile alloc] init];
        t.rect = NSInsetRect(rect, 3.0, 3.0);
        t.entry = d[@"entry"];
        t.label = d[@"label"];
        t.bytes = [d[@"bytes"] unsignedLongLongValue];
        t.packedBytes = [d[@"packed"] unsignedLongLongValue];
        t.isUnsafe = [d[@"unsafe"] boolValue];
        t.isOther = [d[@"other"] boolValue];
        [out addObject:t];
        return;
    }
    double total = 0.0;
    for (NSDictionary *d in items) total += fmax(1.0, (double)[d[@"bytes"] unsignedLongLongValue]);

    double half = total * 0.5;
    double acc = 0.0;
    NSUInteger split = 1;
    for (NSUInteger i = 0; i < items.count - 1; i++) {
        acc += fmax(1.0, (double)[items[i][@"bytes"] unsignedLongLongValue]);
        split = i + 1;
        if (acc >= half) break;
    }
    double frac = fmax(0.05, fmin(0.95, acc / total));
    NSRect r1, r2;
    if (rect.size.width >= rect.size.height) {
        CGFloat w1 = round(rect.size.width * frac * 2.0) * 0.5;
        r1 = NSMakeRect(rect.origin.x, rect.origin.y, w1, rect.size.height);
        r2 = NSMakeRect(rect.origin.x + w1, rect.origin.y, rect.size.width - w1, rect.size.height);
    } else {
        CGFloat h1 = round(rect.size.height * frac * 2.0) * 0.5;
        r1 = NSMakeRect(rect.origin.x, rect.origin.y, rect.size.width, h1);
        r2 = NSMakeRect(rect.origin.x, rect.origin.y + h1, rect.size.width, rect.size.height - h1);
    }
    [self squarifyItems:[items subarrayWithRange:NSMakeRange(0, split)] inRect:r1 outTiles:out];
    [self squarifyItems:[items subarrayWithRange:NSMakeRange(split, items.count - split)] inRect:r2 outTiles:out];
}

- (void)rebuildLayout {
    [_tiles removeAllObjects];
    [_hoverFracs removeAllObjects];
    [_selectFracs removeAllObjects];
    if (_entries.count == 0 || self.bounds.size.width < 20.0 || self.bounds.size.height < 20.0) {
        [_labelOverlay setNeedsDisplay:YES];
        [self renderMetal];
        return;
    }

    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    uint64_t total = 0;
    for (BldBrowseEntry *e in _entries) {
        if (e.isDir && e.size <= 0) continue;
        uint64_t weight = (uint64_t)MAX(16, e.size);
        total += weight;
        [items addObject:@{
            @"entry": e,
            @"label": e.path.lastPathComponent ?: e.path,
            @"bytes": @(weight),
            @"packed": @((uint64_t)MAX(0, e.packedSize)),
            @"unsafe": @(e.isUnsafe),
            @"other": @NO
        }];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        uint64_t va = [a[@"bytes"] unsignedLongLongValue];
        uint64_t vb = [b[@"bytes"] unsignedLongLongValue];
        return (va > vb) ? NSOrderedAscending : (va < vb ? NSOrderedDescending : NSOrderedSame);
    }];

    if (items.count > 48) {
        uint64_t otherBytes = 0, otherPacked = 0;
        NSUInteger otherCount = items.count - 47;
        for (NSUInteger i = 47; i < items.count; i++) {
            otherBytes += [items[i][@"bytes"] unsignedLongLongValue];
            otherPacked += [items[i][@"packed"] unsignedLongLongValue];
        }
        items = [[items subarrayWithRange:NSMakeRange(0, 47)] mutableCopy];
        [items addObject:@{
            @"label": [NSString stringWithFormat:@"%lu smaller items", (unsigned long)otherCount],
            @"bytes": @(otherBytes),
            @"packed": @(otherPacked),
            @"unsafe": @NO,
            @"other": @YES
        }];
    }

    if (total > 0) {
        [self squarifyItems:items inRect:NSInsetRect(self.bounds, 8.0, 6.0) outTiles:_tiles];
    }
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        BldTreemapTile *t = _tiles[i];
        BOOL hov = ((NSInteger)i == _hoveredIndex);
        BOOL sel = (t.entry && _selectedPath && [t.entry.path isEqualToString:_selectedPath]);
        [_hoverFracs addObject:@(hov ? 1.0 : 0.0)];
        [_selectFracs addObject:@(sel ? 1.0 : 0.0)];
    }
    if (_forcedHoverIndex >= 0 && _forcedHoverIndex < (NSInteger)_tiles.count) {
        /* Update hover geometry directly without firing callbacks during layout. */
        NSInteger hidx = _forcedHoverIndex;
        _hoveredIndex = hidx;
        BldTreemapTile *ht = _tiles[(NSUInteger)hidx];
        uint64_t maxB = 1;
        for (BldTreemapTile *x in _tiles) if (x.bytes > maxB) maxB = x.bytes;
        float fill = [self fillLevelForTile:ht maxBytes:maxB];
        _pointerPt = NSMakePoint(ht.rect.origin.x + ht.rect.size.width * 0.54,
                                 ht.rect.origin.y + ht.rect.size.height * (1.0f - fill) + 8.0);
        _pointerVelX = 0.72f;
        if ((NSUInteger)hidx < _hoverFracs.count) _hoverFracs[(NSUInteger)hidx] = @1.0;
    }
    [_labelOverlay setNeedsDisplay:YES];
    [self renderMetal];
}

- (float)fillLevelForTile:(BldTreemapTile *)t maxBytes:(uint64_t)maxB {
    if (t.isOther) return 0.56f;
    if (t.isUnsafe) return 0.68f;
    if (t.entry && t.entry.packedSize > 0 && t.entry.size > 0) {
        double ratio = fmax(0.0, fmin(1.0, 1.0 - (double)t.entry.packedSize / (double)t.entry.size));
        /* Higher saved % = fuller luminous blood tank, always leaving 16..34% smoky headspace */
        return (float)(0.66 + 0.18 * ratio);
    }
    double szFrac = (maxB > 0) ? sqrt((double)t.bytes / (double)maxB) : 0.5;
    return (float)(0.66 + 0.16 * szFrac);
}

- (NSUInteger)buildInstancesInto:(BldTileInstance *)outBuf maxCount:(NSUInteger)maxCount scale:(CGFloat)scale {
    if (!outBuf || maxCount == 0 || _tiles.count == 0) return 0;
    uint64_t maxB = 1;
    for (BldTreemapTile *t in _tiles) if (t.bytes > maxB) maxB = t.bytes;
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    float vw = (float)MAX(1.0, self.bounds.size.width * scale);
    float vh = (float)MAX(1.0, self.bounds.size.height * scale);

    NSUInteger n = MIN(_tiles.count, maxCount);
    NSUInteger emitted = 0;
    for (NSUInteger i = 0; i < n; i++) {
        BldTreemapTile *t = _tiles[i];
        if (t.rect.size.width < 2.0 || t.rect.size.height < 2.0) continue;
        float fill = [self fillLevelForTile:t maxBytes:maxB];
        float hov = (i < _hoverFracs.count) ? _hoverFracs[i].floatValue : 0.0f;
        float sel = (i < _selectFracs.count) ? _selectFracs[i].floatValue : 0.0f;
        float isHovTarget = ((NSInteger)i == _hoveredIndex) ? 1.0f : 0.0f;
        float lx = isHovTarget > 0.5f ? (float)((_pointerPt.x - t.rect.origin.x) * scale) : (float)(t.rect.size.width * scale * 0.5);
        float ly = isHovTarget > 0.5f ? (float)((_pointerPt.y - t.rect.origin.y) * scale) : (float)(t.rect.size.height * scale * (1.0f - fill));
        float vx = isHovTarget > 0.5f ? _pointerVelX : 0.0f;

        BldTileInstance inst = {0};
        inst.rect_px[0] = (float)(t.rect.origin.x * scale);
        inst.rect_px[1] = (float)(t.rect.origin.y * scale);
        inst.rect_px[2] = (float)(t.rect.size.width * scale);
        inst.rect_px[3] = (float)(t.rect.size.height * scale);

        inst.view_and_time[0] = vw;
        inst.view_and_time[1] = vh;
        inst.view_and_time[2] = reduce ? 0.0f : _shaderTime;
        inst.view_and_time[3] = reduce ? 1.0f : 0.0f;

        inst.state[0] = fill;
        inst.state[1] = fmodf((float)i * 1.618034f * 2.0f * (float)M_PI, 8.0f);
        inst.state[2] = hov;
        inst.state[3] = sel;

        inst.pointer[0] = lx;
        inst.pointer[1] = ly;
        inst.pointer[2] = vx;
        inst.pointer[3] = t.isUnsafe ? 1.0f : 0.0f;

        inst.style[0] = (float)(MIN(9.0, MIN(t.rect.size.width, t.rect.size.height) * 0.22) * scale);
        inst.style[1] = t.isOther ? 0.85f : 0.22f;
        inst.style[2] = t.isOther ? 0.45f : (t.isUnsafe ? 0.92f : (0.78f + 0.26f * fill));
        inst.style[3] = 0.0f;

        outBuf[emitted++] = inst;
    }
    return emitted;
}

- (void)renderMetal {
    if (!_metalLayer || !_metalCtx.available || !_metalCtx.tileBloodPipeline) {
        [self setNeedsDisplay:YES];
        return;
    }
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w < 1.0 || h < 1.0) return;
    CGFloat scale = self.window.backingScaleFactor ?: (NSScreen.mainScreen.backingScaleFactor ?: 2.0);
    _metalLayer.drawableSize = CGSizeMake(MAX(1.0, w * scale), MAX(1.0, h * scale));
    id<CAMetalDrawable> drawable = [_metalLayer nextDrawable];
    if (!drawable) return;

    BldTileInstance instances[64];
    NSUInteger count = [self buildInstancesInto:instances maxCount:64 scale:scale];

    id<MTLCommandBuffer> cb = [_metalCtx.queue commandBuffer];
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = drawable.texture;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.0028, 0.0020, 0.0024, 1.0);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    if (count > 0) {
        [enc setRenderPipelineState:_metalCtx.tileBloodPipeline];
        [enc setVertexBytes:instances length:count * sizeof(BldTileInstance) atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:count];
    }
    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
}

- (CGImageRef)snapshotCGImageAtScale:(CGFloat)scale {
    if (!_metalCtx.available || !_metalCtx.tileBloodPipeline) return NULL;
    NSUInteger pw = (NSUInteger)MAX(1.0, round(self.bounds.size.width * scale));
    NSUInteger ph = (NSUInteger)MAX(1.0, round(self.bounds.size.height * scale));
    MTLTextureDescriptor *td = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                     width:pw height:ph mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [_metalCtx.device newTextureWithDescriptor:td];
    if (!tex) return NULL;

    BldTileInstance instances[64];
    NSUInteger count = [self buildInstancesInto:instances maxCount:64 scale:scale];

    id<MTLCommandBuffer> cb = [_metalCtx.queue commandBuffer];
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = tex;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.0028, 0.0020, 0.0024, 1.0);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    if (count > 0) {
        [enc setRenderPipelineState:_metalCtx.tileBloodPipeline];
        [enc setVertexBytes:instances length:count * sizeof(BldTileInstance) atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:count];
    }
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];

    size_t bpr = pw * 4;
    uint8_t *bytes = malloc(bpr * ph);
    if (!bytes) return NULL;
    [tex getBytes:bytes bytesPerRow:bpr fromRegion:MTLRegionMake2D(0, 0, pw, ph) mipmapLevel:0];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef cg = CGBitmapContextCreate(bytes, pw, ph, 8, bpr, cs,
                                            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGImageRef img = cg ? CGBitmapContextCreateImage(cg) : NULL;
    if (cg) CGContextRelease(cg);
    CGColorSpaceRelease(cs);
    free(bytes);
    return img;
}

- (BOOL)stepAnimation:(double)dt {
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    BOOL dirty = NO;
    if (!reduce && !self.hidden) {
        _shaderTime = fmodf(_shaderTime + (float)dt, 8.0f);
        dirty = YES;
    }
    /* Smooth exponential decay on cursor wake velocity */
    if (fabsf(_pointerVelX) > 0.005f && _forcedHoverIndex < 0) {
        _pointerVelX *= (float)exp(-dt * 5.8);
        dirty = YES;
    } else if (_forcedHoverIndex < 0) {
        _pointerVelX = 0.0f;
    }

    CGFloat k = reduce ? 1.0 : (CGFloat)(1.0 - exp(-dt * 12.0));
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        BldTreemapTile *t = _tiles[i];
        CGFloat ht = ((NSInteger)i == _hoveredIndex) ? 1.0 : 0.0;
        CGFloat st = (t.entry && _selectedPath && [t.entry.path isEqualToString:_selectedPath]) ? 1.0 : 0.0;
        if (i < _hoverFracs.count) {
            CGFloat cur = _hoverFracs[i].doubleValue;
            if (fabs(ht - cur) > 0.004) { _hoverFracs[i] = @(cur + (ht - cur) * k); dirty = YES; }
            else if (cur != ht) { _hoverFracs[i] = @(ht); dirty = YES; }
        }
        if (i < _selectFracs.count) {
            CGFloat cur = _selectFracs[i].doubleValue;
            if (fabs(st - cur) > 0.004) { _selectFracs[i] = @(cur + (st - cur) * k); dirty = YES; }
            else if (cur != st) { _selectFracs[i] = @(st); dirty = YES; }
        }
    }
    if (dirty || !self.hidden) {
        [self renderMetal];
    }
    return dirty || (!reduce && !self.hidden);
}

- (void)applyForcedHoverIndex:(NSInteger)idx {
    if (_inForcedHover) return;
    _inForcedHover = YES;
    _forcedHoverIndex = idx;
    if (idx >= 0 && idx < (NSInteger)_tiles.count) {
        _hoveredIndex = idx;
        BldTreemapTile *t = _tiles[(NSUInteger)idx];
        uint64_t maxB = 1;
        for (BldTreemapTile *x in _tiles) if (x.bytes > maxB) maxB = x.bytes;
        float fill = [self fillLevelForTile:t maxBytes:maxB];
        _pointerPt = NSMakePoint(t.rect.origin.x + t.rect.size.width * 0.54,
                                 t.rect.origin.y + t.rect.size.height * (1.0f - fill) + 8.0);
        _pointerVelX = 0.72f;
        if ((NSUInteger)idx < _hoverFracs.count) _hoverFracs[(NSUInteger)idx] = @1.0;
        if (_onHoverEntry) _onHoverEntry(t.entry);
        [_labelOverlay setNeedsDisplay:YES];
        [self renderMetal];
    }
    _inForcedHover = NO;
}

- (void)applyForcedSelectIndex:(NSInteger)idx {
    if (idx >= 0 && idx < (NSInteger)_tiles.count) {
        BldTreemapTile *t = _tiles[(NSUInteger)idx];
        if (!t.isOther && t.entry) {
            _selectedPath = t.entry.path;
            if ((NSUInteger)idx < _selectFracs.count) _selectFracs[(NSUInteger)idx] = @1.0;
            if (_onSelectEntry) _onSelectEntry(t.entry);
            [_labelOverlay setNeedsDisplay:YES];
            [self renderMetal];
        }
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}

- (NSInteger)tileIndexAtPoint:(NSPoint)pt {
    for (NSInteger i = (NSInteger)_tiles.count - 1; i >= 0; i--) {
        if (NSPointInRect(pt, _tiles[(NSUInteger)i].rect)) return i;
    }
    return -1;
}

- (void)mouseMoved:(NSEvent *)event {
    _forcedHoverIndex = -1;
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    double now = CFAbsoluteTimeGetCurrent();
    if (_lastPointerWallTime > 0.0) {
        double dt = fmax(0.004, now - _lastPointerWallTime);
        float vx = (float)((pt.x - _pointerPt.x) / dt / 680.0);
        _pointerVelX = fmaxf(-1.0f, fminf(1.0f, _pointerVelX * 0.45f + vx * 0.55f));
    }
    _lastPointerWallTime = now;
    _pointerPt = pt;
    NSInteger idx = [self tileIndexAtPoint:pt];
    if (idx != _hoveredIndex) {
        _hoveredIndex = idx;
        BldBrowseEntry *he = (idx >= 0 && idx < (NSInteger)_tiles.count) ? _tiles[(NSUInteger)idx].entry : nil;
        if (_onHoverEntry) _onHoverEntry(he);
        [_labelOverlay setNeedsDisplay:YES];
    }
    [self renderMetal];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (_forcedHoverIndex >= 0) return;
    _hoveredIndex = -1;
    _pointerVelX = 0.0f;
    if (_onHoverEntry) _onHoverEntry(nil);
    [_labelOverlay setNeedsDisplay:YES];
    [self renderMetal];
}

- (void)mouseDown:(NSEvent *)event {
    NSInteger idx = [self tileIndexAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (idx >= 0 && idx < (NSInteger)_tiles.count) {
        BldTreemapTile *t = _tiles[(NSUInteger)idx];
        if (!t.isOther && t.entry) {
            _selectedPath = t.entry.path;
            if (_onSelectEntry) _onSelectEntry(t.entry);
            [_labelOverlay setNeedsDisplay:YES];
            [self renderMetal];
            return;
        }
    }
    _selectedPath = nil;
    if (_onSelectEntry) _onSelectEntry(nil);
    [_labelOverlay setNeedsDisplay:YES];
    [self renderMetal];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53) { /* Esc clears selection */
        _selectedPath = nil;
        if (_onSelectEntry) _onSelectEntry(nil);
        [_labelOverlay setNeedsDisplay:YES];
        [self renderMetal];
        return;
    }
    [super keyDown:event];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    /* CoreGraphics fallback only if Metal pipeline unavailable */
    if (_metalLayer && _metalCtx.available && _metalCtx.tileBloodPipeline) return;
    [bld_color_hex(0x0b0809, 0.96) setFill];
    NSRectFill(self.bounds);
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        BldTreemapTile *t = _tiles[i];
        NSBezierPath *tp = [NSBezierPath bezierPathWithRoundedRect:t.rect xRadius:7.0 yRadius:7.0];
        [bld_color_hex(t.isUnsafe ? 0x5c0c19 : 0x8e1222, 0.88) setFill];
        [tp fill];
        if (t.entry && _selectedPath && [t.entry.path isEqualToString:_selectedPath]) {
            [COL_TEXT_PRIMARY setStroke];
            tp.lineWidth = 2.0;
            [tp stroke];
        }
    }
}

- (void)drawOverlayLabelsInBounds:(NSRect)bounds {
    if (_tiles.count == 0) {
        NSString *empty = @"No files to visualize";
        NSDictionary *ea = @{ NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium], NSForegroundColorAttributeName: COL_TEXT_TERTIARY };
        NSSize es = [empty sizeWithAttributes:ea];
        [empty drawAtPoint:NSMakePoint((bounds.size.width - es.width) * 0.5, (bounds.size.height - es.height) * 0.5) withAttributes:ea];
        return;
    }

    NSShadow *txtShadow = [[NSShadow alloc] init];
    txtShadow.shadowColor = bld_color_hex(0x090304, 0.82);
    txtShadow.shadowOffset = NSMakeSize(0, -1.0);
    txtShadow.shadowBlurRadius = 6.0;

    for (NSUInteger i = 0; i < _tiles.count; i++) {
        BldTreemapTile *t = _tiles[i];
        NSRect tr = t.rect;
        if (tr.size.width < 18.0 || tr.size.height < 18.0) continue;

        /* Bottom-left anchored Leech typography (00:00–00:05 video!) */
        if (tr.size.width >= 68.0 && tr.size.height >= 44.0) {
            CGFloat pad = 12.0;
            BOOL isLarge = (tr.size.width >= 180.0 && tr.size.height >= 120.0);
            BOOL isMed   = (tr.size.width >= 120.0 && tr.size.height >= 76.0);
            CGFloat szPt = isLarge ? 25.0 : (isMed ? 19.0 : 13.0);

            NSString *szStr = format_bytes_str(t.entry ? (uint64_t)MAX(0, t.entry.size) : t.bytes);
            NSDictionary *sa = @{
                NSFontAttributeName: display_serif_tabular_font(szPt, NSFontWeightBold),
                NSForegroundColorAttributeName: bld_color_hex(0xf8f1ec, 1.0),
                NSShadowAttributeName: txtShadow
            };
            NSSize szS = [szStr sizeWithAttributes:sa];

            NSString *ratioStr = nil;
            if (isLarge && t.entry && t.entry.packedSize > 0 && t.entry.size > 0) {
                double pct = (1.0 - (double)t.entry.packedSize / (double)t.entry.size) * 100.0;
                if (fabs(pct) < 0.05) ratioStr = @"0% saved";
                else if (pct < 0.0 && pct > -1.0) ratioStr = [NSString stringWithFormat:@"%.1f%% saved", pct];
                else ratioStr = [NSString stringWithFormat:@"%.0f%% saved", pct];
            }

            CGFloat bottomY = NSMaxY(tr) - pad - szS.height;
            [szStr drawAtPoint:NSMakePoint(tr.origin.x + pad, bottomY) withAttributes:sa];
            if (ratioStr.length > 0) {
                NSDictionary *ra = @{
                    NSFontAttributeName: tabular_sans_font(12.0, NSFontWeightMedium),
                    NSForegroundColorAttributeName: [bld_color_hex(0xf4eae4, 1.0) colorWithAlphaComponent:0.78],
                    NSShadowAttributeName: txtShadow
                };
                [ratioStr drawAtPoint:NSMakePoint(tr.origin.x + pad + szS.width + 8.0, bottomY + szS.height - 17.0) withAttributes:ra];
            }

            /* Crisp entry name right above the New York serif byte size */
            CGFloat lx = tr.origin.x + pad;
            CGFloat nameY = bottomY - 20.0;
            if (t.isUnsafe) {
                NSImage *wSym = bld_symbol(@"exclamationmark.triangle.fill", 12.0, NSFontWeightSemibold, COL_WARNING);
                if (wSym) {
                    [wSym drawInRect:NSMakeRect(lx, nameY + 2.0, wSym.size.width, wSym.size.height)
                            fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
                    lx += wSym.size.width + 5.0;
                }
            }
            NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
            ps.lineBreakMode = NSLineBreakByTruncatingMiddle;
            NSDictionary *na = @{
                NSFontAttributeName: [NSFont systemFontOfSize:(isLarge ? 13.0 : 12.0) weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: [bld_color_hex(0xf8f1ec, 1.0) colorWithAlphaComponent:0.94],
                NSShadowAttributeName: txtShadow,
                NSParagraphStyleAttributeName: ps
            };
            [t.label drawInRect:NSMakeRect(lx, nameY, MAX(10.0, NSMaxX(tr) - lx - pad), 18.0) withAttributes:na];
        } else if (t.isUnsafe) {
            NSImage *wSym = bld_symbol(@"exclamationmark.triangle.fill", 12.0, NSFontWeightSemibold, COL_WARNING);
            if (tr.size.width >= 96.0 && tr.size.height >= 20.0 && wSym) {
                CGFloat lx = tr.origin.x + 8.0;
                [wSym drawInRect:NSMakeRect(lx, round(NSMidY(tr) - wSym.size.height * 0.5), wSym.size.width, wSym.size.height)
                        fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
                lx += wSym.size.width + 5.0;
                NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
                ps.lineBreakMode = NSLineBreakByTruncatingMiddle;
                NSDictionary *na = @{
                    NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
                    NSForegroundColorAttributeName: bld_color_hex(0xffb5ba, 1.0),
                    NSShadowAttributeName: txtShadow,
                    NSParagraphStyleAttributeName: ps
                };
                [t.label drawInRect:NSMakeRect(lx, round(NSMidY(tr) - 8.0), MAX(10.0, NSMaxX(tr) - lx - 8.0), 16.0) withAttributes:na];
            } else if (wSym) {
                [wSym drawInRect:NSMakeRect(round(NSMidX(tr) - wSym.size.width * 0.5),
                                            round(NSMidY(tr) - wSym.size.height * 0.5),
                                            wSym.size.width, wSym.size.height)
                        fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
            }
        }
    }
}
@end

/* Root Drag-Receiving Content View */
@protocol BldDropHostDelegate <NSObject>
- (void)bldDragEnteredAtPoint:(NSPoint)pt;
- (void)bldDragUpdatedAtPoint:(NSPoint)pt;
- (void)bldDragExited;
- (void)bldPointerMovedToPoint:(NSPoint)pt;
- (BOOL)bldHandleDroppedURLs:(NSArray<NSURL *> *)urls optionHeld:(BOOL)optionHeld;
@end

@interface BldRootContentView : NSView
@property (nonatomic, weak) id<BldDropHostDelegate> dropDelegate;
@end

@implementation BldRootContentView
- (BOOL)isFlipped { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseMoved | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil]];
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    [_dropDelegate bldPointerMovedToPoint:pt];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    [_dropDelegate bldDragEnteredAtPoint:pt];
    return NSDragOperationCopy;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    [_dropDelegate bldDragUpdatedAtPoint:pt];
    return NSDragOperationCopy;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [_dropDelegate bldDragExited];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    [_dropDelegate bldDragExited];
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[NSURL.class]
                                               options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    if (urls.count == 0) return NO;
    BOOL optionHeld = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    return [_dropDelegate bldHandleDroppedURLs:urls optionHeld:optionHeld];
}
@end

typedef struct BldListCallbackCtx {
    __unsafe_unretained NSMutableArray<BldBrowseEntry *> *entries;
    uint64_t unsafe_count;
} BldListCallbackCtx;

static int32_t browse_entry_trampoline(void *ctx, const bld_entry *e) {
    BldListCallbackCtx *c = (BldListCallbackCtx *)ctx;
    if (!c || !e) return 0;
    BldBrowseEntry *item = [[BldBrowseEntry alloc] init];
    item.path = [NSString stringWithUTF8String:e->path] ?: @"";
    item.size = e->size;
    item.packedSize = e->packed_size;
    item.mtime = e->mtime;
    item.mode = e->mode;
    item.isDir = e->is_dir != 0;
    item.isEncrypted = e->is_encrypted != 0;
    item.isSymlink = e->is_symlink != 0;
    item.linkTarget = [NSString stringWithUTF8String:e->link_target] ?: @"";
    item.isUnsafe = (bld_path_is_safe_extract(e->path, strlen(e->path)) == 0);
    if (item.isUnsafe) c->unsafe_count++;

    if (!item.isDir && item.size > 0 && item.packedSize > 0) {
        double pct = (1.0 - ((double)item.packedSize / (double)item.size)) * 100.0;
        item.ratioVal = pct;
        item.ratioText = [NSString stringWithFormat:@"%.1f%%", pct];
    } else {
        item.ratioVal = -999.0;
        item.ratioText = @"—";
    }

    NSMutableArray<NSString *> *flags = [NSMutableArray array];
    if (item.isUnsafe) [flags addObject:@"SLIP"];
    if (item.isEncrypted) [flags addObject:@"AES"];
    if (item.isDir) [flags addObject:@"DIR"];
    if (item.isSymlink) [flags addObject:@"LINK"];
    item.flagsText = flags.count > 0 ? [flags componentsJoinedByString:@" · "] : @"";
    [c->entries addObject:item];
    return 0;
}

typedef struct BldJobProgressCtx {
    __unsafe_unretained id controller;
    _Atomic int32_t cancel_flag;
    uint64_t start_ms;
} BldJobProgressCtx;

static uint64_t now_ms_monotonic(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)ts.tv_nsec / 1000000ULL;
}

/* ============================================================================
 * Main App Controller / Delegate
 * ========================================================================== */

@interface BldAppController : NSObject <
    NSApplicationDelegate,
    NSWindowDelegate,
    NSTableViewDataSource,
    NSTableViewDelegate,
    NSTextFieldDelegate,
    BldDropHostDelegate
>
@property (nonatomic, assign) bld_gui_config config;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) BldRootContentView *rootView;
@property (nonatomic, strong) BldMetalContext *metalCtx;
@property (nonatomic, strong) BldMetalSurfaceView *backdropView;

/* Unified Titlebar */
@property (nonatomic, strong) NSTextField *wordmarkLabel;
@property (nonatomic, strong) BldSlidingSegmentedControl *modeSwitcher;
@property (nonatomic, strong) BldActionButton *logsToggleBtn;

/* Compress View */
@property (nonatomic, strong) NSView *compressContainer;
@property (nonatomic, strong) BldDropVesselView *dropZone;
@property (nonatomic, strong) BldActionButton *clearStagedBtn;
@property (nonatomic, strong) NSTextField *formatLabel;
@property (nonatomic, strong) BldFormatButton *formatButton;
@property (nonatomic, strong) NSMenu *formatMenu;
@property (nonatomic, strong) BldSurfaceView *optionsCard;
@property (nonatomic, strong) BldSurfaceView *checksScrim;
@property (nonatomic, strong) BldSurfaceView *statusScrim;
@property (nonatomic, strong) BldCelebrationOverlayView *celebrationView;
@property (nonatomic, strong) NSTextField *methodLabel;
@property (nonatomic, strong) NSTextField *methodValLabel;
@property (nonatomic, strong) NSTextField *backendPill;
@property (nonatomic, strong) BldTactileSlider *levelSlider;
@property (nonatomic, strong) NSArray<NSTextField *> *sliderTickLabels;
@property (nonatomic, strong) BldHairlineView *cardDivider;
@property (nonatomic, strong) NSTextField *splitLabel;
@property (nonatomic, strong) BldUnderlineField *splitWell;
@property (nonatomic, strong) NSTextField *splitHintLabel;
@property (nonatomic, strong) NSTextField *pwLabel;
@property (nonatomic, strong) BldUnderlineField *pwWell;
@property (nonatomic, strong) NSTextField *repeatLabel;
@property (nonatomic, strong) BldUnderlineField *repeatWell;
@property (nonatomic, strong) NSTextField *pwHintLabel;
@property (nonatomic, strong) BldCheckbox *aesCheckbox;
@property (nonatomic, strong) NSTextField *aesNoteLabel;
@property (nonatomic, strong) BldCheckbox *excludeMacCheckbox;
@property (nonatomic, strong) BldCheckbox *verifyCheckbox;
@property (nonatomic, strong) BldCheckbox *trashCheckbox;
@property (nonatomic, strong) BldCheckbox *separateCheckbox;
@property (nonatomic, strong) BldActionButton *primaryBtn;

/* Browse View */
@property (nonatomic, strong) NSView *browseContainer;
@property (nonatomic, strong) NSTextField *archiveNameLabel;
@property (nonatomic, strong) NSTextField *archiveEncPill;
@property (nonatomic, strong) NSTextField *archiveMetaLabel;
@property (nonatomic, strong) NSTextField *heroMetricLabel;
@property (nonatomic, strong) NSTextField *heroMetricSub;
@property (nonatomic, strong) BldSlidingSegmentedControl *listMapSwitcher;
@property (nonatomic, strong) BldRatioTubeView *ratioTube;
@property (nonatomic, strong) BldHairlineView *browseDivider;
@property (nonatomic, strong) BldActionButton *extractAllBtn;
@property (nonatomic, strong) BldActionButton *extractSelBtn;
@property (nonatomic, strong) BldActionButton *testBtn;
@property (nonatomic, strong) BldActionButton *addFilesBtn;
@property (nonatomic, strong) BldSearchPillView *searchPill;
@property (nonatomic, strong) BldNoticeBannerView *noticeBanner;
@property (nonatomic, strong) NSScrollView *tableScroll;
@property (nonatomic, strong) NSTableView *browseTable;
@property (nonatomic, strong) BldTreemapView *treemapView;
@property (nonatomic, strong) BldTileDetailCard *tileDetailCard;

/* Shared Slim Footer (Optional liquid progress vessel + single quiet status line) */
@property (nonatomic, strong) BldMetalSurfaceView *progressView;
@property (nonatomic, strong) BldStatusDotView *statusDot;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextField *statusRightLabel;
@property (nonatomic, assign) NSInteger previewHoverTileIdx;
@property (nonatomic, assign) NSInteger previewSelectTileIdx;

/* Console-Grade Diagnostics Logs Drawer */
@property (nonatomic, strong) NSView *logDrawer;
@property (nonatomic, strong) BldHairlineView *logTopLine;
@property (nonatomic, strong) BldSlidingSegmentedControl *logFilter;
@property (nonatomic, strong) BldActionButton *logCopyBtn;
@property (nonatomic, strong) BldActionButton *saveLogBtn;
@property (nonatomic, strong) BldActionButton *clearLogBtn;
@property (nonatomic, strong) NSScrollView *logScroll;
@property (nonatomic, strong) NSTextView *logTextView;
@property (nonatomic, strong) BldActionButton *jumpBottomBtn;

/* State */
@property (nonatomic, assign) BOOL browseMode;
@property (nonatomic, assign) BOOL mapMode;
@property (nonatomic, assign) BOOL logOpen;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL previewProgressActive;
@property (nonatomic, assign) uint32_t toolMask;
@property (nonatomic, assign) int32_t selectedFormat;
@property (nonatomic, assign) int32_t lastValidFormat;
@property (nonatomic, strong) NSMutableArray<NSString *> *stagedPaths;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *stagedBreakdown;
@property (nonatomic, assign) uint64_t stagedTotalBytes;
@property (nonatomic, copy, nullable) NSString *currentArchivePath;
@property (nonatomic, assign) int32_t currentArchiveFmt;
@property (nonatomic, copy, nullable) NSString *currentArchivePassword;
@property (nonatomic, assign) uint64_t currentArchiveFileSize;
@property (nonatomic, assign) uint64_t currentArchiveTotalBytes;
@property (nonatomic, assign) uint64_t currentArchivePackedBytes;
@property (nonatomic, assign) uint64_t currentArchiveEncryptedCount;
@property (nonatomic, assign) uint64_t currentArchiveUnsafeCount;
@property (nonatomic, assign) BOOL currentArchiveHasPacked;
@property (nonatomic, assign) int64_t currentArchiveMaxEntrySize;
@property (nonatomic, strong) NSMutableArray<BldBrowseEntry *> *allEntries;
@property (nonatomic, strong) NSMutableArray<BldBrowseEntry *> *filteredEntries;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *logLines;
@property (nonatomic, assign) BOOL logPinnedBottom;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong, nullable) NSTimer *animTimer;
@property (nonatomic, assign) float shaderTime;
@property (nonatomic, assign) float shaderDragTarget;
@property (nonatomic, assign) float shaderDragCurrent;
@property (nonatomic, assign) float shaderProgressGoal;
@property (nonatomic, assign) float shaderProgressLevel;
@property (nonatomic, assign) float shaderProgressVel;
@property (nonatomic, assign) float shaderVelocity;
@property (nonatomic, assign) float shaderPulseDone;
@property (nonatomic, assign) float shaderPulseError;
@property (nonatomic, assign) uint32_t shaderMode;
@property (nonatomic, assign) BldFluidPhase fluidPhase;
@property (nonatomic, assign) double fluidPhaseElapsed;
@property (nonatomic, assign) float fluidGoal;
@property (nonatomic, assign) float fluidLevel;
@property (nonatomic, assign) float fluidVel;
@property (nonatomic, assign) float uiChromeAlpha;
@property (nonatomic, assign) float celebrateAlpha;
@property (nonatomic, assign) float celebrateScale;
@property (nonatomic, assign) float celebrateScaleVel;
@property (nonatomic, assign) BOOL celebratePreviewLocked;
@property (nonatomic, copy, nullable) NSString *pendingDoneStatusMsg;
@property (nonatomic, assign) NSPoint pointerUV;
@property (nonatomic, assign) double lastFrameWallTime;
@property (nonatomic, assign) double wakeUntilTime;
@property (nonatomic, strong, nullable) NSPopover *toolPopover;
@property (nonatomic, assign) BOOL initialOpenHandled;
@property (nonatomic, assign) BldJobProgressCtx *activeProgressCtx;

- (instancetype)initWithConfig:(const bld_gui_config *)cfg;
- (void)reportProgressDone:(uint64_t)done total:(uint64_t)total name:(NSString *)name elapsedMs:(uint64_t)ms;
@end

static int32_t worker_progress_cb(void *ctx, uint64_t done, uint64_t total, const char *name) {
    BldJobProgressCtx *c = (BldJobProgressCtx *)ctx;
    if (!c) return 0;
    if (atomic_load(&c->cancel_flag) != 0) return 1;
    NSString *nm = name ? ([NSString stringWithUTF8String:name] ?: @"") : @"";
    uint64_t elapsed = now_ms_monotonic() - c->start_ms;
    BldAppController *ctrl = c->controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        [ctrl reportProgressDone:done total:total name:nm elapsedMs:elapsed];
    });
    return 0;
}

@implementation BldAppController

- (instancetype)initWithConfig:(const bld_gui_config *)cfg {
    self = [super init];
    if (!self) return nil;
    if (cfg) {
        _config = *cfg;
    } else {
        _config.preview_progress_milli = -1;
    }
    _workerQueue = dispatch_queue_create("dev.bld.worker", DISPATCH_QUEUE_SERIAL);
    _stagedPaths = [NSMutableArray array];
    _stagedBreakdown = [NSMutableArray array];
    _allEntries = [NSMutableArray array];
    _filteredEntries = [NSMutableArray array];
    _logLines = [NSMutableArray array];
    _selectedFormat = BLD_FMT_ZIP;
    _lastValidFormat = BLD_FMT_ZIP;
    _pointerUV = NSMakePoint(0.5, 0.5);
    _logPinnedBottom = YES;
    _fluidPhase = BLD_FLUID_IDLE;
    _uiChromeAlpha = 1.0f;
    _celebrateScale = 1.0f;
    _toolMask = (_config.tool_mask != 0) ? _config.tool_mask : bld_gui_probe_tool_mask();
    return self;
}

/* ============================================================================
 * Console-Grade Logs Drawer (12pt tabular mono, 1.45x lh, aligned gutter!)
 * ========================================================================== */

- (void)appendLogLevel:(NSString *)level message:(NSString *)message {
    if (!message) return;
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss";
    NSString *ts = [df stringFromDate:[NSDate date]];
    NSString *lvl = level ?: @"INFO";
    /* Normalize CMD -> EXEC for crisp 4-char semantic column */
    if ([lvl isEqualToString:@"CMD"]) lvl = @"EXEC";

    NSArray<NSString *> *parts = [message componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *line = parts[i];
        if (line.length == 0 && i > 0) continue;
        [_logLines addObject:@{
            @"ts": (i == 0 ? ts : @""),
            @"level": (i == 0 ? lvl : @""),
            @"msg": line
        }];
    }
    if (_logLines.count > 1200) {
        [_logLines removeObjectsInRange:NSMakeRange(0, _logLines.count - 1200)];
    }
    [self refreshLogFilterCounts];
    [self refreshLogTextView];
}

- (void)refreshLogFilterCounts {
    if (!_logFilter) return;
    NSInteger allC = 0, warnC = 0, errC = 0;
    for (NSDictionary *e in _logLines) {
        NSString *lvl = e[@"level"];
        if (lvl.length == 0) continue;
        allC++;
        if ([lvl isEqualToString:@"WARN"]) warnC++;
        else if ([lvl isEqualToString:@"ERR"]) errC++;
    }
    [_logFilter setTitle:[NSString stringWithFormat:@"All %ld", (long)allC] forSegment:0];
    [_logFilter setTitle:[NSString stringWithFormat:@"Warn %ld", (long)warnC] forSegment:1];
    [_logFilter setTitle:[NSString stringWithFormat:@"Err %ld", (long)errC] forSegment:2];
}

- (void)refreshLogTextView {
    if (!_logTextView) return;
    NSInteger filter = _logFilter ? _logFilter.selectedIndex : 0;
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    NSFont *font = mono_font(12.0, NSFontWeightRegular);
    NSFont *bfont = mono_font(12.0, NSFontWeightSemibold);

    /* Aligned tab stops: ts gutter (0..76), semantic tag (76..126), body (126+) */
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.minimumLineHeight = 17.4;
    ps.maximumLineHeight = 17.4;
    ps.headIndent = 126.0;
    ps.tabStops = @[
        [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:76.0 options:@{}],
        [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:126.0 options:@{}]
    ];

    NSString *lastLvl = @"INFO";
    for (NSDictionary *entry in _logLines) {
        NSString *rawLvl = entry[@"level"];
        NSString *effLvl = rawLvl.length > 0 ? rawLvl : lastLvl;
        if (rawLvl.length > 0) lastLvl = rawLvl;

        if (filter == 1 && !([effLvl isEqualToString:@"WARN"] || [effLvl isEqualToString:@"ERR"])) continue;
        if (filter == 2 && ![effLvl isEqualToString:@"ERR"]) continue;

        NSColor *tagCol = bld_color_hex(0x88787e, 1.0);
        NSColor *bodyCol = COL_TEXT_BODY_SOFT;
        if ([rawLvl isEqualToString:@"EXEC"]) tagCol = COL_ACCENT_TEXT;
        else if ([rawLvl isEqualToString:@"WARN"]) { tagCol = COL_WARNING; bodyCol = bld_color_hex(0xf3d49c, 1.0); }
        else if ([rawLvl isEqualToString:@"ERR"])  { tagCol = COL_ERROR; bodyCol = bld_color_hex(0xffb5ba, 1.0); }
        else if ([rawLvl isEqualToString:@"OK"])   { tagCol = COL_SAGE; }

        NSString *ts = entry[@"ts"];
        NSString *tagStr = rawLvl.length > 0 ? rawLvl : @"";
        NSString *msg = entry[@"msg"] ?: @"";

        [out appendAttributedString:[[NSAttributedString alloc] initWithString:(ts.length > 0 ? ts : @"")
            attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: bld_color_hex(0x7c6e73, 1.0), NSParagraphStyleAttributeName: ps }]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t"
            attributes:@{ NSFontAttributeName: font, NSParagraphStyleAttributeName: ps }]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:tagStr
            attributes:@{ NSFontAttributeName: bfont, NSForegroundColorAttributeName: tagCol, NSParagraphStyleAttributeName: ps }]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t"
            attributes:@{ NSFontAttributeName: font, NSParagraphStyleAttributeName: ps }]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:[msg stringByAppendingString:@"\n"]
            attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: bodyCol, NSParagraphStyleAttributeName: ps }]];
    }

    [_logTextView.textStorage setAttributedString:out];
    if (_logPinnedBottom && out.length > 0) {
        [_logTextView scrollRangeToVisible:NSMakeRange(out.length - 1, 1)];
    }
    _jumpBottomBtn.hidden = _logPinnedBottom;
}

- (void)logScrollBoundsChanged:(NSNotification *)note {
    (void)note;
    NSClipView *cv = _logScroll.contentView;
    CGFloat maxY = MAX(0.0, _logTextView.bounds.size.height - cv.bounds.size.height);
    BOOL atBottom = (cv.bounds.origin.y >= maxY - 12.0);
    _logPinnedBottom = atBottom;
    _jumpBottomBtn.hidden = atBottom;
}

- (void)jumpLogBottomClicked:(id)sender {
    (void)sender;
    _logPinnedBottom = YES;
    NSUInteger len = _logTextView.textStorage.length;
    if (len > 0) [_logTextView scrollRangeToVisible:NSMakeRange(len - 1, 1)];
    _jumpBottomBtn.hidden = YES;
}

/* ============================================================================
 * App Menu Bar & Keyboard Shortcuts
 * ========================================================================== */

- (void)buildMainMenu {
    NSMenu *menubar = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"About bld" action:@selector(showAbout:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Hide bld" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"Quit bld" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [menubar addItem:appItem];

    NSMenuItem *fileItem = [[NSMenuItem alloc] initWithTitle:@"File" action:nil keyEquivalent:@""];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *openItem = [fileMenu addItemWithTitle:@"Open Archive or Files…" action:@selector(chooseFilesClicked:) keyEquivalent:@"o"];
    openItem.target = self;
    [fileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *extAll = [fileMenu addItemWithTitle:@"Extract All…" action:@selector(extractAllClicked:) keyEquivalent:@"e"];
    extAll.target = self;
    NSMenuItem *extSel = [fileMenu addItemWithTitle:@"Extract Selected…" action:@selector(extractSelectedClicked:) keyEquivalent:@"E"];
    extSel.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    extSel.target = self;
    NSMenuItem *testIt = [fileMenu addItemWithTitle:@"Test Integrity" action:@selector(testIntegrityClicked:) keyEquivalent:@"t"];
    testIt.target = self;
    [fileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *cancelIt = [fileMenu addItemWithTitle:@"Cancel Operation" action:@selector(cancelClicked:) keyEquivalent:@"."];
    cancelIt.target = self;
    fileItem.submenu = fileMenu;
    [menubar addItem:fileItem];

    NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:@"Edit" action:nil keyEquivalent:@""];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *findIt = [editMenu addItemWithTitle:@"Filter Entries" action:@selector(focusSearch:) keyEquivalent:@"f"];
    findIt.target = self;
    editItem.submenu = editMenu;
    [menubar addItem:editItem];

    NSMenuItem *fmtItem = [[NSMenuItem alloc] initWithTitle:@"Format" action:nil keyEquivalent:@""];
    NSMenu *fmtMenu = [[NSMenu alloc] initWithTitle:@"Format"];
    for (size_t i = 0; i < kFormatCatalogCount; i++) {
        const BldFormatMeta *m = &kFormatCatalog[i];
        if (!m->key_equiv || m->key_equiv[0] == '\0') continue;
        NSString *t = [NSString stringWithUTF8String:m->title];
        NSString *ke = [NSString stringWithUTF8String:m->key_equiv];
        NSMenuItem *mi = [fmtMenu addItemWithTitle:t action:@selector(formatShortcutTriggered:) keyEquivalent:ke];
        mi.keyEquivalentModifierMask = NSEventModifierFlagControl | NSEventModifierFlagShift;
        mi.tag = m->fmt;
        mi.target = self;
    }
    fmtItem.submenu = fmtMenu;
    [menubar addItem:fmtItem];

    NSMenuItem *viewItem = [[NSMenuItem alloc] initWithTitle:@"View" action:nil keyEquivalent:@""];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    NSMenuItem *togBrowse = [viewMenu addItemWithTitle:@"Toggle Browse Mode" action:@selector(toggleModeMenu:) keyEquivalent:@"b"];
    togBrowse.target = self;
    NSMenuItem *togMap = [viewMenu addItemWithTitle:@"Toggle Archive Map" action:@selector(toggleMapMenu:) keyEquivalent:@"m"];
    togMap.target = self;
    NSMenuItem *togLogs = [viewMenu addItemWithTitle:@"Toggle Logs Drawer" action:@selector(toggleLogsClicked:) keyEquivalent:@"l"];
    togLogs.target = self;
    viewItem.submenu = viewMenu;
    [menubar addItem:viewItem];

    NSApp.mainMenu = menubar;
}

- (void)showAbout:(id)sender {
    (void)sender;
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"bld";
    a.informativeText = [NSString stringWithFormat:
        @"Minimal obsidian-and-crimson macOS archiver.\n"
         "Hybrid AppKit + Metal UI · Blood 0.0.22 core\n"
         "libarchive: %s\n"
         "Metal: %@",
        bld_libarchive_version(),
        _metalCtx.available ? (_metalCtx.device.name ?: @"Active") : @"Flat fallback"];
    a.alertStyle = NSAlertStyleInformational;
    [a addButtonWithTitle:@"OK"];
    [a runModal];
}

/* ============================================================================
 * UI Construction
 * ========================================================================== */

- (NSTextField *)makeLabel:(NSString *)text size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color align:(NSTextAlignment)align {
    NSTextField *l = [NSTextField labelWithString:text];
    l.font = [NSFont systemFontOfSize:MAX(12.0, size) weight:weight];
    l.textColor = color;
    l.alignment = align;
    l.backgroundColor = NSColor.clearColor;
    l.drawsBackground = NO;
    return l;
}

- (void)populateFormatMenu {
    NSMenu *menu = [[NSMenu alloc] init];
    menu.autoenablesItems = NO;

    BldFormatGroup groups[] = { BLD_GRP_CORE, BLD_GRP_OPTIONAL, BLD_GRP_DEFERRED };
    NSString *groupTitles[] = { @"CORE (SYSTEM)", @"OPTIONAL (DETECTED)", @"DEFERRED" };

    for (int g = 0; g < 3; g++) {
        if (g > 0) [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *hdr = [[NSMenuItem alloc] initWithTitle:groupTitles[g] action:nil keyEquivalent:@""];
        hdr.enabled = NO;
        hdr.attributedTitle = [[NSAttributedString alloc] initWithString:groupTitles[g] attributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: COL_TEXT_TERTIARY,
            NSKernAttributeName: @(0.5)
        }];
        [menu addItem:hdr];

        for (size_t i = 0; i < kFormatCatalogCount; i++) {
            const BldFormatMeta *m = &kFormatCatalog[i];
            if (m->group != groups[g]) continue;
            BOOL avail = YES;
            if (m->tool_id >= 0) avail = (_toolMask & (1u << (uint32_t)m->tool_id)) != 0;
            NSString *baseTitle = [NSString stringWithUTF8String:m->title];
            NSString *display = baseTitle;
            if (!avail && m->brew_cmd) {
                NSString *pkg = [[NSString stringWithUTF8String:m->brew_cmd]
                    stringByReplacingOccurrencesOfString:@"brew install " withString:@""];
                display = [NSString stringWithFormat:@"%@  (install %@)", baseTitle, pkg];
            } else if (m->shortcut_label && m->shortcut_label[0] != '\0') {
                display = [NSString stringWithFormat:@"%@   %s", baseTitle, m->shortcut_label];
            }
            NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:display action:@selector(formatMenuItemPicked:) keyEquivalent:@""];
            it.target = self;
            it.tag = m->fmt;
            it.enabled = YES;
            it.state = (m->fmt == _selectedFormat) ? NSControlStateValueOn : NSControlStateValueOff;
            if (!avail) {
                it.attributedTitle = [[NSAttributedString alloc] initWithString:display attributes:@{
                    NSForegroundColorAttributeName: COL_WARNING,
                    NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular]
                }];
            } else {
                it.attributedTitle = [[NSAttributedString alloc] initWithString:display attributes:@{
                    NSForegroundColorAttributeName: COL_TEXT_PRIMARY,
                    NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular]
                }];
            }
            [menu addItem:it];
        }
    }
    _formatMenu = menu;
    _formatButton.dropdownMenu = menu;
}

- (void)buildUI {
    NSRect winRect = NSMakeRect(0, 0, kCompressW, kCompressH);
    NSWindowStyleMask mask = NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable |
                             NSWindowStyleMaskFullSizeContentView;
    _window = [[NSWindow alloc] initWithContentRect:winRect
                                          styleMask:mask
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"bld";
    _window.titleVisibility = NSWindowTitleHidden;
    _window.titlebarAppearsTransparent = YES;
    _window.backgroundColor = COL_BG_CANVAS;
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _window.delegate = self;
    _window.minSize = NSMakeSize(420, 560);
    _window.movableByWindowBackground = YES;
    _window.releasedWhenClosed = NO;

    _rootView = [[BldRootContentView alloc] initWithFrame:winRect];
    _rootView.dropDelegate = self;
    [_rootView registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    _window.contentView = _rootView;

    _metalCtx = [[BldMetalContext alloc] initWithShaderOverride:_config.shader_path];

    /* Layer 1: Full-window volumetric Metal backdrop */
    _backdropView = [[BldMetalSurfaceView alloc] initWithFrame:winRect context:_metalCtx progressBar:NO];
    [_rootView addSubview:_backdropView];

    /* Unified Titlebar (respects macOS traffic lights cleanly!) */
    _wordmarkLabel = [NSTextField labelWithString:@"bld."];
    NSMutableAttributedString *wm = [[NSMutableAttributedString alloc] initWithString:@"bld."];
    [wm addAttribute:NSFontAttributeName value:display_serif_font(26.0, NSFontWeightBold) range:NSMakeRange(0, 3)];
    [wm addAttribute:NSForegroundColorAttributeName value:COL_TEXT_PRIMARY range:NSMakeRange(0, 3)];
    [wm addAttribute:NSFontAttributeName value:display_serif_font(27.0, NSFontWeightBold) range:NSMakeRange(3, 1)];
    [wm addAttribute:NSForegroundColorAttributeName value:COL_ACCENT_DOT range:NSMakeRange(3, 1)];
    _wordmarkLabel.attributedStringValue = wm;
    _wordmarkLabel.alignment = NSTextAlignmentLeft;
    _wordmarkLabel.drawsBackground = NO;
    [_rootView addSubview:_wordmarkLabel];

    _modeSwitcher = [[BldSlidingSegmentedControl alloc] initWithSegments:@[@"Compress", @"Browse"] symbols:nil];
    _modeSwitcher.segFontSize = 12.0;
    _modeSwitcher.target = self;
    _modeSwitcher.action = @selector(modeSwitcherChanged:);
    [_modeSwitcher setAccessibilityLabel:@"Switch between Compress and Browse"];
    [_rootView addSubview:_modeSwitcher];

    _logsToggleBtn = [[BldActionButton alloc] initWithTitle:@""
                                                     symbol:@"terminal"
                                                      style:BLD_BTN_GHOST
                                                     target:self
                                                     action:@selector(toggleLogsClicked:)];
    _logsToggleBtn.symbolSize = 14.0;
    _logsToggleBtn.toolTip = @"Toggle Logs Drawer (⌘L)";
    [_logsToggleBtn setAccessibilityLabel:@"Toggle Logs Drawer"];
    [_rootView addSubview:_logsToggleBtn];

    /* ================= Compress View ================= */
    _compressContainer = [[BldFlippedView alloc] initWithFrame:NSZeroRect];
    [_rootView addSubview:_compressContainer];

    _dropZone = [[BldDropVesselView alloc] initWithFrame:NSZeroRect];
    __weak BldAppController *weakSelf = self;
    _dropZone.onClick = ^{ [weakSelf chooseFilesClicked:nil]; };
    [_compressContainer addSubview:_dropZone];

    _clearStagedBtn = [[BldActionButton alloc] initWithTitle:@""
                                                      symbol:@"xmark"
                                                       style:BLD_BTN_GHOST
                                                      target:self
                                                      action:@selector(clearStagedClicked:)];
    _clearStagedBtn.symbolSize = 12.0;
    _clearStagedBtn.toolTip = @"Clear staged items";
    _clearStagedBtn.hidden = YES;
    [_dropZone addSubview:_clearStagedBtn];

    _formatLabel = [self makeLabel:@"Format" size:13.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    [_compressContainer addSubview:_formatLabel];

    _formatButton = [[BldFormatButton alloc] initWithFrame:NSZeroRect];
    [self populateFormatMenu];
    [_compressContainer addSubview:_formatButton];

    /* Stepped Obsidian Options Surface (NO cage borders!) */
    _optionsCard = [[BldSurfaceView alloc] initWithFrame:NSZeroRect];
    [_compressContainer addSubview:_optionsCard];

    _methodLabel = [self makeLabel:@"Method" size:13.0 weight:NSFontWeightSemibold color:COL_TEXT_PRIMARY align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_methodLabel];

    _methodValLabel = [self makeLabel:@"Normal" size:13.0 weight:NSFontWeightRegular color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_methodValLabel];

    _backendPill = [NSTextField labelWithString:@"deflate · -6"];
    _backendPill.font = mono_font(12.0, NSFontWeightMedium);
    _backendPill.textColor = COL_ACCENT_TEXT;
    _backendPill.alignment = NSTextAlignmentCenter;
    _backendPill.wantsLayer = YES;
    _backendPill.layer.backgroundColor = bld_color_hex(0xd8152d, 0.14).CGColor;
    _backendPill.layer.cornerRadius = 6.0;
    _backendPill.drawsBackground = NO;
    [_optionsCard addSubview:_backendPill];

    _levelSlider = [[BldTactileSlider alloc] initWithFrame:NSZeroRect];
    _levelSlider.target = self;
    _levelSlider.action = @selector(sliderChanged:);
    [_optionsCard addSubview:_levelSlider];

    NSArray<NSString *> *ticks = @[@"Store", @"Fastest", @"Fast", @"Normal", @"Better", @"Ultra"];
    NSMutableArray<NSTextField *> *tickLabels = [NSMutableArray array];
    for (NSUInteger i = 0; i < ticks.count; i++) {
        NSTextField *tl = [NSTextField labelWithString:ticks[i]];
        tl.font = [NSFont systemFontOfSize:12.0 weight:(i == 3 ? NSFontWeightSemibold : NSFontWeightRegular)];
        tl.textColor = (i == 3) ? COL_TEXT_PRIMARY : COL_TEXT_TERTIARY;
        tl.alignment = NSTextAlignmentCenter;
        tl.drawsBackground = NO;
        [_optionsCard addSubview:tl];
        [tickLabels addObject:tl];
    }
    _sliderTickLabels = tickLabels;

    _cardDivider = [[BldHairlineView alloc] initWithFrame:NSZeroRect];
    [_optionsCard addSubview:_cardDivider];

    _splitLabel = [self makeLabel:@"Split" size:13.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_splitLabel];
    _splitWell = [[BldUnderlineField alloc] initSecure:NO placeholder:@"e.g. 5 MB" mono:YES];
    _splitWell.input.delegate = self;
    [_splitWell.input setAccessibilityLabel:@"Split volume size"];
    [_optionsCard addSubview:_splitWell];

    _splitHintLabel = [self makeLabel:@"" size:12.0 weight:NSFontWeightRegular color:COL_WARNING align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_splitHintLabel];

    _pwLabel = [self makeLabel:@"Password" size:13.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_pwLabel];
    _pwWell = [[BldUnderlineField alloc] initSecure:YES placeholder:@"Optional encryption key" mono:NO];
    _pwWell.input.delegate = self;
    [_pwWell.input setAccessibilityLabel:@"Archive password"];
    [_optionsCard addSubview:_pwWell];

    _repeatLabel = [self makeLabel:@"Repeat" size:13.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_repeatLabel];
    _repeatWell = [[BldUnderlineField alloc] initSecure:YES placeholder:@"Confirm password" mono:NO];
    _repeatWell.input.delegate = self;
    [_repeatWell.input setAccessibilityLabel:@"Repeat archive password"];
    [_optionsCard addSubview:_repeatWell];

    _pwHintLabel = [self makeLabel:@"" size:12.0 weight:NSFontWeightMedium color:COL_ERROR align:NSTextAlignmentLeft];
    [_optionsCard addSubview:_pwHintLabel];

    _aesCheckbox = [[BldCheckbox alloc] initWithTitle:@"Use AES-256 encryption"
                                              checked:NO
                                               target:self
                                               action:@selector(controlStateChanged:)
                                              tooltip:@"Genuine AES-256 only — never falls back to weak ZipCrypto."];
    [_optionsCard addSubview:_aesCheckbox];

    _aesNoteLabel = [self makeLabel:@"" size:12.0 weight:NSFontWeightRegular color:COL_TEXT_DIS_SUB align:NSTextAlignmentLeft];
    _aesNoteLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_optionsCard addSubview:_aesNoteLabel];

    /* Smoked obsidian scrim behind checkboxes while blood fluid rises (alpha = 0 at rest!) */
    _checksScrim = [[BldSurfaceView alloc] initWithFrame:NSZeroRect];
    _checksScrim.cornerRadius = 11.0;
    _checksScrim.topColor = bld_color_hex(0x0d090b, 0.72);
    _checksScrim.bottomColor = bld_color_hex(0x090607, 0.78);
    _checksScrim.specAlpha = 0.06;
    _checksScrim.alphaValue = 0.0;
    [_compressContainer addSubview:_checksScrim];

    /* Option Checkboxes (13pt, crimson anodized fill!) */
    _excludeMacCheckbox = [[BldCheckbox alloc] initWithTitle:@"Exclude Mac resource forks"
                                                     checked:YES
                                                      target:self
                                                      action:@selector(controlStateChanged:)
                                                     tooltip:@"Skips ._*, .DS_Store, __MACOSX/, and AppleDouble metadata."];
    _verifyCheckbox = [[BldCheckbox alloc] initWithTitle:@"Verify compression integrity"
                                                 checked:YES
                                                  target:self
                                                  action:@selector(controlStateChanged:)
                                                 tooltip:@"Reads back and verifies the archive before completing."];
    _trashCheckbox = [[BldCheckbox alloc] initWithTitle:@"Move file(s) to Trash after compression"
                                                checked:NO
                                                 target:self
                                                 action:@selector(controlStateChanged:)
                                                tooltip:@"Only moves originals to Trash after verified success and lstat identity check."];
    _separateCheckbox = [[BldCheckbox alloc] initWithTitle:@"Archive items separately"
                                                   checked:NO
                                                    target:self
                                                    action:@selector(controlStateChanged:)
                                                   tooltip:@"Creates one archive per dropped input item."];
    [_compressContainer addSubview:_excludeMacCheckbox];
    [_compressContainer addSubview:_verifyCheckbox];
    [_compressContainer addSubview:_trashCheckbox];
    [_compressContainer addSubview:_separateCheckbox];

    _primaryBtn = [[BldActionButton alloc] initWithTitle:@"Compress"
                                                  symbol:@"archivebox.fill"
                                                   style:BLD_BTN_PRIMARY
                                                  target:self
                                                  action:@selector(primaryActionClicked:)];
    [_primaryBtn setAccessibilityLabel:@"Compress staged files"];
    [_compressContainer addSubview:_primaryBtn];

    /* ================= Browse View (Leech + Pinterest Showcase!) ================= */
    _browseContainer = [[BldFlippedView alloc] initWithFrame:NSZeroRect];
    _browseContainer.hidden = YES;
    [_rootView addSubview:_browseContainer];

    _archiveNameLabel = [NSTextField labelWithString:@"No archive open"];
    _archiveNameLabel.font = display_serif_font(23.0, NSFontWeightSemibold);
    _archiveNameLabel.textColor = COL_TEXT_PRIMARY;
    _archiveNameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _archiveNameLabel.drawsBackground = NO;
    [_browseContainer addSubview:_archiveNameLabel];

    _archiveEncPill = [NSTextField labelWithString:@""];
    _archiveEncPill.font = mono_font(12.0, NSFontWeightSemibold);
    _archiveEncPill.textColor = COL_ENCRYPTED;
    _archiveEncPill.alignment = NSTextAlignmentCenter;
    _archiveEncPill.wantsLayer = YES;
    _archiveEncPill.layer.backgroundColor = bld_color_hex(0xd8152d, 0.16).CGColor;
    _archiveEncPill.layer.cornerRadius = 6.0;
    _archiveEncPill.drawsBackground = NO;
    _archiveEncPill.hidden = YES;
    [_browseContainer addSubview:_archiveEncPill];

    _archiveMetaLabel = [self makeLabel:@"Drop an archive to inspect its contents" size:12.0 weight:NSFontWeightRegular color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    _archiveMetaLabel.font = tabular_sans_font(12.5, NSFontWeightRegular);
    [_browseContainer addSubview:_archiveMetaLabel];

    _heroMetricLabel = [NSTextField labelWithString:@"—"];
    _heroMetricLabel.font = display_serif_tabular_font(36.0, NSFontWeightBold);
    _heroMetricLabel.textColor = COL_TEXT_PRIMARY;
    _heroMetricLabel.alignment = NSTextAlignmentRight;
    _heroMetricLabel.drawsBackground = NO;
    [_browseContainer addSubview:_heroMetricLabel];

    _heroMetricSub = [self makeLabel:@"saved" size:12.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentRight];
    [_browseContainer addSubview:_heroMetricSub];

    _listMapSwitcher = [[BldSlidingSegmentedControl alloc] initWithSegments:@[@"List", @"Map"]
                                                                    symbols:@[@"list.bullet", @"square.grid.2x2"]];
    _listMapSwitcher.segFontSize = 12.0;
    _listMapSwitcher.target = self;
    _listMapSwitcher.action = @selector(listMapChanged:);
    [_browseContainer addSubview:_listMapSwitcher];

    _ratioTube = [[BldRatioTubeView alloc] initWithFrame:NSZeroRect];
    [_browseContainer addSubview:_ratioTube];

    _browseDivider = [[BldHairlineView alloc] initWithFrame:NSZeroRect];
    [_browseContainer addSubview:_browseDivider];

    _extractAllBtn = [[BldActionButton alloc] initWithTitle:@"Extract All"
                                                     symbol:@"tray.and.arrow.down"
                                                      style:BLD_BTN_PRIMARY
                                                     target:self
                                                     action:@selector(extractAllClicked:)];
    _extractAllBtn.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    _extractAllBtn.symbolSize = 13.5;
    _extractSelBtn = [[BldActionButton alloc] initWithTitle:@"Extract Selected"
                                                     symbol:@"arrow.down.doc"
                                                      style:BLD_BTN_SECONDARY
                                                     target:self
                                                     action:@selector(extractSelectedClicked:)];
    _testBtn = [[BldActionButton alloc] initWithTitle:@"Test Integrity"
                                               symbol:@"checkmark.shield"
                                                style:BLD_BTN_SECONDARY
                                               target:self
                                               action:@selector(testIntegrityClicked:)];
    _addFilesBtn = [[BldActionButton alloc] initWithTitle:@"Add Files"
                                                   symbol:@"plus"
                                                    style:BLD_BTN_SECONDARY
                                                   target:self
                                                   action:@selector(addFilesClicked:)];
    [_browseContainer addSubview:_extractAllBtn];
    [_browseContainer addSubview:_extractSelBtn];
    [_browseContainer addSubview:_testBtn];
    [_browseContainer addSubview:_addFilesBtn];

    _searchPill = [[BldSearchPillView alloc] initWithFrame:NSZeroRect];
    _searchPill.input.delegate = self;
    [_searchPill.input setAccessibilityLabel:@"Filter archive entries"];
    [_browseContainer addSubview:_searchPill];

    _noticeBanner = [[BldNoticeBannerView alloc] initWithFrame:NSZeroRect];
    _noticeBanner.hidden = YES;
    [_browseContainer addSubview:_noticeBanner];

    /* Card-less Edge-to-Edge NSTableView (34pt rows, zero gridlines!) */
    _tableScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _tableScroll.hasVerticalScroller = YES;
    _tableScroll.hasHorizontalScroller = NO;
    _tableScroll.borderType = NSNoBorder;
    _tableScroll.drawsBackground = NO;

    _browseTable = [[NSTableView alloc] initWithFrame:NSZeroRect];
    _browseTable.delegate = self;
    _browseTable.dataSource = self;
    _browseTable.backgroundColor = NSColor.clearColor;
    _browseTable.usesAlternatingRowBackgroundColors = NO;
    _browseTable.rowHeight = 34.0;
    _browseTable.allowsMultipleSelection = YES;
    _browseTable.allowsColumnReordering = NO;
    _browseTable.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    _browseTable.intercellSpacing = NSMakeSize(0.0, 0.0);
    _browseTable.gridStyleMask = NSTableViewGridNone;
    NSTableHeaderView *hv = [[NSTableHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 800, 28.0)];
    hv.wantsLayer = YES;
    hv.layer.backgroundColor = bld_color_hex(0x0f0b0d, 0.96).CGColor;
    _browseTable.headerView = hv;
    _browseTable.doubleAction = @selector(tableDoubleClicked:);
    _browseTable.target = self;
    [_browseTable setAccessibilityLabel:@"Archive contents table"];

    struct { const char *ident; const char *title; CGFloat width; CGFloat minW; } cols[] = {
        { "path",   "NAME",    440, 220 },
        { "size",   "SIZE",     96,  72 },
        { "packed", "PACKED",   96,  72 },
        { "ratio",  "RATIO",    84,  68 },
        { "flags",  "FLAGS",   104,  76 }
    };
    for (int i = 0; i < 5; i++) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithUTF8String:cols[i].ident]];
        c.headerCell = [[BldTableHeaderCell alloc] initTextCell:[NSString stringWithUTF8String:cols[i].title]];
        c.title = [NSString stringWithUTF8String:cols[i].title];
        c.width = cols[i].width;
        c.minWidth = cols[i].minW;
        c.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:c.identifier ascending:YES];
        [_browseTable addTableColumn:c];
    }
    _tableScroll.documentView = _browseTable;
    [_browseContainer addSubview:_tableScroll];

    /* Interactive GPU Leech Blood-Tank Treemap (`Map` mode!) */
    _treemapView = [[BldTreemapView alloc] initWithFrame:NSZeroRect metalContext:_metalCtx];
    _treemapView.hidden = YES;
    _treemapView.onHoverEntry = ^(BldBrowseEntry * _Nullable entry) {
        BldAppController *s = weakSelf;
        if (!s || !s.browseMode || !s.mapMode) return;
        if (!entry) {
            s.statusRightLabel.hidden = YES;
            s.statusRightLabel.stringValue = @"";
            [s setStatusMessage:@"Area shows entry size · click to inspect or extract" dotColor:COL_TEXT_DISABLED glowing:NO];
        } else {
            NSString *sz = format_bytes_str((uint64_t)MAX(0, entry.size));
            NSString *pk = entry.packedSize > 0 ? format_bytes_str((uint64_t)entry.packedSize) : @"—";
            NSString *rt = (entry.packedSize > 0 && entry.size > 0) ? entry.ratioText : @"—";
            s.statusRightLabel.stringValue = [NSString stringWithFormat:@"%@  ·  %@  ·  %@", sz, pk, rt];
            s.statusRightLabel.hidden = NO;
            [s setStatusMessage:entry.path dotColor:(entry.isUnsafe ? COL_ERROR : COL_ACCENT_DOT) glowing:entry.isUnsafe];
        }
        [s relayoutViews];
    };
    _treemapView.onSelectEntry = ^(BldBrowseEntry * _Nullable entry) {
        BldAppController *s = weakSelf;
        if (!s) return;
        if (!entry) {
            [s.browseTable deselectAll:nil];
            s.tileDetailCard.entry = nil;
            s.tileDetailCard.hidden = YES;
        } else {
            NSUInteger idx = [s.filteredEntries indexOfObject:entry];
            if (idx != NSNotFound) {
                [s.browseTable selectRowIndexes:[NSIndexSet indexSetWithIndex:idx] byExtendingSelection:NO];
            }
            s.tileDetailCard.entry = entry;
            s.tileDetailCard.hidden = !s.mapMode;
        }
        [s updateControlsForFormatAndValidation];
    };
    [_browseContainer addSubview:_treemapView];

    /* Leech-style compact Selection Detail Card (bottom-right of Map view) */
    _tileDetailCard = [[BldTileDetailCard alloc] initWithFrame:NSZeroRect];
    _tileDetailCard.hidden = YES;
    _tileDetailCard.onExtract = ^(BldBrowseEntry *entry) {
        BldAppController *s = weakSelf;
        if (s && entry && !entry.isUnsafe) [s extractSelectedPaths:@[entry.path]];
    };
    _tileDetailCard.onClose = ^{
        BldAppController *s = weakSelf;
        if (!s) return;
        s.treemapView.selectedPath = nil;
        s.tileDetailCard.entry = nil;
        s.tileDetailCard.hidden = YES;
        [s.browseTable deselectAll:nil];
        [s.treemapView.labelOverlay setNeedsDisplay:YES];
        [s.treemapView renderMetal];
        [s updateControlsForFormatAndValidation];
    };
    [_browseContainer addSubview:_tileDetailCard];

    /* ================= Shared Slim Footer (NO duplicate Ready pill!) ================= */
    _progressView = [[BldMetalSurfaceView alloc] initWithFrame:NSZeroRect context:_metalCtx progressBar:YES];
    _progressView.hidden = YES;
    [_rootView addSubview:_progressView];

    _statusScrim = [[BldSurfaceView alloc] initWithFrame:NSZeroRect];
    _statusScrim.cornerRadius = 8.0;
    _statusScrim.topColor = bld_color_hex(0x0d090b, 0.72);
    _statusScrim.bottomColor = bld_color_hex(0x090607, 0.76);
    _statusScrim.specAlpha = 0.05;
    _statusScrim.alphaValue = 0.0;
    [_rootView addSubview:_statusScrim];

    _statusDot = [[BldStatusDotView alloc] initWithFrame:NSZeroRect];
    [_rootView addSubview:_statusDot];

    _statusLabel = [self makeLabel:@"Ready" size:12.0 weight:NSFontWeightRegular color:COL_TEXT_SECONDARY align:NSTextAlignmentLeft];
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [_rootView addSubview:_statusLabel];

    _statusRightLabel = [self makeLabel:@"" size:12.0 weight:NSFontWeightMedium color:COL_TEXT_SECONDARY align:NSTextAlignmentRight];
    _statusRightLabel.font = tabular_sans_font(12.0, NSFontWeightMedium);
    _statusRightLabel.hidden = YES;
    [_rootView addSubview:_statusRightLabel];

    /* ================= Full-Window Completion Celebration Overlay ================= */
    _celebrationView = [[BldCelebrationOverlayView alloc] initWithFrame:NSZeroRect];
    _celebrationView.hidden = YES;
    _celebrationView.alphaValue = 0.0;
    _celebrationView.onDismiss = ^{ [weakSelf dismissCelebrationEarly]; };
    [_rootView addSubview:_celebrationView];

    /* ================= Console-Grade Diagnostics Logs Drawer ================= */
    _logDrawer = [[BldFlippedView alloc] initWithFrame:NSZeroRect];
    _logDrawer.wantsLayer = YES;
    _logDrawer.layer.backgroundColor = COL_BG_LOG.CGColor;
    _logDrawer.hidden = YES;
    [_rootView addSubview:_logDrawer];

    _logTopLine = [[BldHairlineView alloc] initWithFrame:NSZeroRect];
    [_logDrawer addSubview:_logTopLine];

    _logFilter = [[BldSlidingSegmentedControl alloc] initWithSegments:@[@"All 0", @"Warn 0", @"Err 0"] symbols:nil];
    _logFilter.segFontSize = 12.0;
    _logFilter.target = self;
    _logFilter.action = @selector(logFilterChanged:);
    [_logDrawer addSubview:_logFilter];

    _logCopyBtn = [[BldActionButton alloc] initWithTitle:@"Copy" symbol:@"doc.on.doc" style:BLD_BTN_GHOST target:self action:@selector(copyLogClicked:)];
    _logCopyBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    _logCopyBtn.symbolSize = 12.0;
    _saveLogBtn = [[BldActionButton alloc] initWithTitle:@"Save" symbol:@"square.and.arrow.down" style:BLD_BTN_GHOST target:self action:@selector(saveLogClicked:)];
    _saveLogBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    _saveLogBtn.symbolSize = 12.0;
    _clearLogBtn = [[BldActionButton alloc] initWithTitle:@"Clear" symbol:@"trash" style:BLD_BTN_GHOST target:self action:@selector(clearLogClicked:)];
    _clearLogBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    _clearLogBtn.symbolSize = 12.0;
    [_logDrawer addSubview:_logCopyBtn];
    [_logDrawer addSubview:_saveLogBtn];
    [_logDrawer addSubview:_clearLogBtn];

    _logScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _logScroll.hasVerticalScroller = YES;
    _logScroll.borderType = NSNoBorder;
    _logScroll.drawsBackground = YES;
    _logScroll.backgroundColor = COL_BG_LOG;
    _logScroll.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(logScrollBoundsChanged:)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:_logScroll.contentView];

    _logTextView = [[NSTextView alloc] initWithFrame:NSZeroRect];
    _logTextView.editable = NO;
    _logTextView.selectable = YES;
    _logTextView.drawsBackground = YES;
    _logTextView.backgroundColor = COL_BG_LOG;
    _logTextView.textContainerInset = NSMakeSize(16.0, 10.0);
    _logTextView.autoresizingMask = NSViewWidthSizable;
    _logScroll.documentView = _logTextView;
    [_logDrawer addSubview:_logScroll];

    _jumpBottomBtn = [[BldActionButton alloc] initWithTitle:@"Jump to bottom"
                                                     symbol:@"arrow.down"
                                                      style:BLD_BTN_SECONDARY
                                                     target:self
                                                     action:@selector(jumpLogBottomClicked:)];
    _jumpBottomBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    _jumpBottomBtn.symbolSize = 12.0;
    _jumpBottomBtn.hidden = YES;
    [_logDrawer addSubview:_jumpBottomBtn];

    [self updateControlsForFormatAndValidation];
    [self relayoutViews];

    /* Seed clean diagnostics entries (parse each native diag line individually!) */
    char nativeDiag[4096] = {0};
    if (bld_diag_copy(nativeDiag, sizeof(nativeDiag)) > 0) {
        NSString *rawDiag = [NSString stringWithUTF8String:nativeDiag] ?: @"";
        for (NSString *rawLine in [rawDiag componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
            NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (line.length == 0) continue;
            if ([line hasPrefix:@"exec: "]) {
                [self appendLogLevel:@"EXEC" message:[line substringFromIndex:6]];
            } else if ([line hasPrefix:@"error: "] || [line hasPrefix:@"ERR: "]) {
                [self appendLogLevel:@"ERR" message:line];
            } else if ([line hasPrefix:@"warn: "] || [line hasPrefix:@"WARN: "]) {
                [self appendLogLevel:@"WARN" message:line];
            } else {
                [self appendLogLevel:@"INFO" message:line];
            }
        }
    }
    [self appendLogLevel:(_metalCtx.available ? @"OK" : @"WARN") message:_metalCtx.statusNote];
    [self appendLogLevel:@"INFO" message:[NSString stringWithFormat:@"libarchive: %s · tool_mask=0x%x",
                                          bld_libarchive_version(), _toolMask]];
}

/* ============================================================================
 * Deterministic Manual Layout (Zero Overlap, Generous Breathing Room!)
 * ========================================================================== */

- (void)applyUiChromeVisibility {
    BOOL hideChrome = (_uiChromeAlpha <= 0.005f);
    _wordmarkLabel.alphaValue = _uiChromeAlpha;
    _modeSwitcher.alphaValue = _uiChromeAlpha;
    _logsToggleBtn.alphaValue = _uiChromeAlpha;
    _compressContainer.alphaValue = _uiChromeAlpha;
    _browseContainer.alphaValue = _uiChromeAlpha;
    _statusDot.alphaValue = _uiChromeAlpha;
    _statusLabel.alphaValue = _uiChromeAlpha;

    _wordmarkLabel.hidden = hideChrome;
    _modeSwitcher.hidden = hideChrome;
    _logsToggleBtn.hidden = hideChrome;
    _compressContainer.hidden = _browseMode || hideChrome;
    _browseContainer.hidden = !_browseMode || hideChrome;
    _statusDot.hidden = hideChrome;
    _statusLabel.hidden = hideChrome;
    if (hideChrome) _statusRightLabel.hidden = YES;

    CGFloat scrimAlpha = (!_browseMode && _fluidPhase != BLD_FLUID_IDLE && !hideChrome)
        ? (CGFloat)fmin(1.0, _fluidLevel * 1.45) * _uiChromeAlpha
        : 0.0;
    _checksScrim.alphaValue = scrimAlpha;
    _checksScrim.hidden = (scrimAlpha <= 0.005f);
    _statusScrim.alphaValue = scrimAlpha;
    _statusScrim.hidden = (scrimAlpha <= 0.005f);
    CGFloat cardBoost = (!_browseMode && _fluidPhase != BLD_FLUID_IDLE) ? fminf(1.0f, _fluidLevel * 1.2f) : 0.0f;
    if (fabs(_optionsCard.scrimBoost - cardBoost) > 0.01) {
        _optionsCard.scrimBoost = cardBoost;
        [_optionsCard setNeedsDisplay:YES];
    }

    BOOL showCelebrate = (_celebrateAlpha > 0.005f) &&
        (_fluidPhase == BLD_FLUID_CELEBRATE || _fluidPhase == BLD_FLUID_DRAINING);
    _celebrationView.hidden = !showCelebrate;
    _celebrationView.alphaValue = _celebrateAlpha;
    if (fabs(_celebrationView.contentScale - _celebrateScale) > 0.001) {
        _celebrationView.contentScale = _celebrateScale;
        [_celebrationView setNeedsDisplay:YES];
    }
}

- (void)dismissCelebrationEarly {
    if (_celebratePreviewLocked) return;
    if (_fluidPhase == BLD_FLUID_CELEBRATE) {
        _fluidPhase = BLD_FLUID_DRAINING;
        _fluidPhaseElapsed = 0.0;
        [self wakeAnimationForSeconds:1.2];
    }
}

- (BOOL)shouldShowProgressBar {
    /* On Compress view, the full-window rising blood fluid IS the progress indicator (no duplicate bar!). */
    if (!_browseMode && _fluidPhase != BLD_FLUID_IDLE) return NO;
    return _busy || _previewProgressActive || _shaderMode == 3u;
}

- (void)relayoutViews {
    NSRect b = _rootView.bounds;
    CGFloat W = b.size.width;
    CGFloat H = b.size.height;
    CGFloat pad = 20.0;

    _backdropView.frame = b;
    _celebrationView.frame = b;

    /* Unified Titlebar respecting macOS traffic lights (x: 14..70) */
    _wordmarkLabel.frame = NSMakeRect(84.0, 8.0, 64.0, 32.0);
    _logsToggleBtn.frame = NSMakeRect(W - pad - 32.0, 9.0, 32.0, 28.0);
    _logsToggleBtn.activeTint = _logOpen;
    CGFloat swW = 174.0;
    _modeSwitcher.frame = NSMakeRect(W - pad - 32.0 - 10.0 - swW, 8.0, swW, 30.0);

    /* Logs Drawer (seamless obsidian edge-to-edge panel!) */
    CGFloat logSpace = _logOpen ? kLogH : 0.0;
    if (_logOpen && _fluidPhase != BLD_FLUID_CELEBRATE) {
        _logDrawer.hidden = NO;
        CGFloat ly = H - kLogH;
        _logDrawer.frame = NSMakeRect(0, ly, W, kLogH);
        _logTopLine.frame = NSMakeRect(0, 0, W, 1.0);
        _logFilter.frame = NSMakeRect(16.0, 7.0, 210.0, 26.0);
        _clearLogBtn.frame = NSMakeRect(W - 16.0 - 66.0, 7.0, 66.0, 26.0);
        _saveLogBtn.frame  = NSMakeRect(W - 16.0 - 66.0 - 6.0 - 66.0, 7.0, 66.0, 26.0);
        _logCopyBtn.frame  = NSMakeRect(W - 16.0 - 66.0 - 6.0 - 66.0 - 6.0 - 66.0, 7.0, 66.0, 26.0);
        _logScroll.frame = NSMakeRect(0, 40.0, W, kLogH - 40.0);
        _jumpBottomBtn.frame = NSMakeRect(W - 16.0 - 134.0, kLogH - 38.0, 134.0, 26.0);
    } else {
        _logDrawer.hidden = YES;
    }

    /* Slim Single Footer Status Line + Optional Liquid Metal Progress Vessel */
    BOOL showBar = [self shouldShowProgressBar];
    CGFloat statusH = 22.0;
    CGFloat statusY = H - logSpace - statusH - 8.0;
    _statusScrim.frame = NSMakeRect(pad - 6.0, statusY - 3.0, W - pad * 2.0 + 12.0, statusH + 6.0);
    _statusDot.frame = NSMakeRect(pad, statusY + 4.0, 14.0, 14.0);
    CGFloat rightReserve = (_statusRightLabel.hidden || _statusRightLabel.stringValue.length == 0) ? 0.0
        : ([_statusRightLabel.stringValue sizeWithAttributes:@{ NSFontAttributeName: _statusRightLabel.font }].width + 16.0);
    _statusLabel.frame = NSMakeRect(pad + 18.0, statusY + 2.0, MAX(80.0, W - pad * 2.0 - 18.0 - rightReserve), 18.0);
    if (rightReserve > 0.0) {
        _statusRightLabel.frame = NSMakeRect(W - pad - rightReserve, statusY + 2.0, rightReserve, 18.0);
    }

    CGFloat contentBottom = statusY - 10.0;
    if (showBar) {
        _progressView.hidden = NO;
        CGFloat progY = statusY - kProgressBarH - 6.0;
        _progressView.frame = NSMakeRect(pad, progY, W - pad * 2.0, kProgressBarH);
        contentBottom = progY - 8.0;
    } else {
        _progressView.hidden = YES;
    }

    CGFloat contentTop = kTitleBarH + 4.0;
    CGFloat contentH = MAX(120.0, contentBottom - contentTop);

    /* ================= Compress Layout ================= */
    _compressContainer.hidden = _browseMode;
    _compressContainer.frame = NSMakeRect(0, contentTop, W, contentH);
    if (!_browseMode) {
        CGFloat cw = W - pad * 2.0;
        CGFloat y = 0.0;

        /* Dynamic hint space so card grows gracefully only when validation text shows */
        CGFloat splitHintH = (_splitHintLabel.stringValue.length > 0) ? 17.0 : 0.0;
        CGFloat pwHintH = (_pwHintLabel.stringValue.length > 0) ? 17.0 : 0.0;
        CGFloat cardH = 242.0 + splitHintH + pwHintH;

        /* Fixed bottom chrome below drop vessel */
        CGFloat formatH = 34.0;
        CGFloat checkBlockH = 4.0 * 22.0;
        CGFloat btnH = 40.0;
        CGFloat gaps = 10.0 + 10.0 + 10.0 + 10.0;
        CGFloat dropH = MAX(104.0, MIN(148.0, contentH - (formatH + cardH + checkBlockH + btnH + gaps)));

        /* Focal Hero Drop Vessel */
        _dropZone.frame = NSMakeRect(pad, y, cw, dropH);
        _clearStagedBtn.hidden = (_stagedPaths.count == 0);
        _clearStagedBtn.frame = NSMakeRect(cw - 14.0 - 24.0, 11.0, 24.0, 24.0);
        y += dropH + 10.0;

        /* Sleek Format Row */
        _formatLabel.frame = NSMakeRect(pad + 2.0, y + 7.0, 62.0, 20.0);
        _formatButton.frame = NSMakeRect(pad + 68.0, y, cw - 68.0, formatH);
        y += formatH + 10.0;

        /* Stepped Obsidian Options Card */
        _optionsCard.frame = NSMakeRect(pad, y, cw, cardH);
        CGFloat ix = 16.0;
        CGFloat iw = cw - ix * 2.0;
        CGFloat cy = 11.0;

        _methodLabel.frame = NSMakeRect(ix, cy + 1.0, 56.0, 18.0);
        _methodValLabel.frame = NSMakeRect(ix + 56.0, cy + 1.0, 90.0, 18.0);
        CGFloat pillW = MAX(96.0, [_backendPill.stringValue sizeWithAttributes:@{ NSFontAttributeName: _backendPill.font }].width + 18.0);
        _backendPill.frame = NSMakeRect(ix + iw - pillW, cy - 1.0, pillW, 22.0);
        cy += 24.0;

        _levelSlider.frame = NSMakeRect(ix, cy, iw, 24.0);
        cy += 25.0;

        /* 12pt Stop labels mathematically centered strictly under notches 0..5 */
        for (NSUInteger i = 0; i < _sliderTickLabels.count; i++) {
            CGFloat tx = ix + [_levelSlider xForStop:(CGFloat)i];
            CGFloat lw = 58.0;
            _sliderTickLabels[i].frame = NSMakeRect(round(tx - lw * 0.5), cy, lw, 16.0);
        }
        cy += 22.0;

        _cardDivider.frame = NSMakeRect(ix, cy, iw, 1.0);
        cy += 8.0;

        CGFloat lblW = 72.0;
        CGFloat fldX = ix + lblW + 8.0;
        CGFloat fldW = iw - lblW - 8.0;

        _splitLabel.frame = NSMakeRect(ix, cy + 4.0, lblW, 18.0);
        _splitWell.frame = NSMakeRect(fldX, cy, fldW, 26.0);
        cy += 26.0;
        if (splitHintH > 0) {
            _splitHintLabel.hidden = NO;
            _splitHintLabel.frame = NSMakeRect(fldX + 2.0, cy + 1.0, fldW, 15.0);
            cy += splitHintH;
        } else {
            _splitHintLabel.hidden = YES;
        }
        cy += 6.0;

        _pwLabel.frame = NSMakeRect(ix, cy + 4.0, lblW, 18.0);
        _pwWell.frame = NSMakeRect(fldX, cy, fldW, 26.0);
        cy += 32.0;

        _repeatLabel.frame = NSMakeRect(ix, cy + 4.0, lblW, 18.0);
        _repeatWell.frame = NSMakeRect(fldX, cy, fldW, 26.0);
        cy += 26.0;
        if (pwHintH > 0) {
            _pwHintLabel.hidden = NO;
            _pwHintLabel.frame = NSMakeRect(fldX + 2.0, cy + 1.0, fldW, 15.0);
            cy += pwHintH;
        } else {
            _pwHintLabel.hidden = YES;
        }
        cy += 12.0;

        _aesCheckbox.frame = NSMakeRect(fldX, cy, fldW, 19.0);
        cy += 21.0;
        _aesNoteLabel.frame = NSMakeRect(fldX + 26.0, cy, fldW - 26.0, 16.0);

        y += cardH + 10.0;

        CGFloat checksY = y;
        _checksScrim.frame = NSMakeRect(pad - 6.0, checksY - 5.0, cw + 12.0, 96.0);
        _excludeMacCheckbox.frame = NSMakeRect(pad + 2.0, y, cw - 4.0, 19.0); y += 22.0;
        _verifyCheckbox.frame     = NSMakeRect(pad + 2.0, y, cw - 4.0, 19.0); y += 22.0;
        _trashCheckbox.frame      = NSMakeRect(pad + 2.0, y, cw - 4.0, 19.0); y += 22.0;
        _separateCheckbox.frame   = NSMakeRect(pad + 2.0, y, cw - 4.0, 19.0); y += 22.0;

        y = MAX(y + 10.0, contentH - btnH);
        _primaryBtn.frame = NSMakeRect(pad, y, cw, btnH);
    }

    /* ================= Browse Layout ================= */
    _browseContainer.hidden = !_browseMode;
    _browseContainer.frame = NSMakeRect(0, contentTop, W, contentH);
    if (_browseMode) {
        CGFloat bw = W - pad * 2.0;
        CGFloat y = 2.0;

        /* Borderless Hero Savings Band */
        CGFloat lmW = 148.0;
        _listMapSwitcher.frame = NSMakeRect(W - pad - lmW, y + 14.0, lmW, 30.0);
        _heroMetricLabel.frame = NSMakeRect(W - pad - lmW - 18.0 - 150.0, y - 2.0, 150.0, 42.0);
        _heroMetricSub.frame   = NSMakeRect(W - pad - lmW - 18.0 - 150.0, y + 40.0, 150.0, 16.0);

        CGFloat leftMax = MAX(220.0, W - pad * 2.0 - lmW - 180.0);
        NSSize nameSz = [_archiveNameLabel.stringValue sizeWithAttributes:@{ NSFontAttributeName: _archiveNameLabel.font }];
        CGFloat nameW = MIN(leftMax - (_archiveEncPill.hidden ? 0.0 : 88.0), nameSz.width + 8.0);
        _archiveNameLabel.frame = NSMakeRect(pad, y + 4.0, MAX(120.0, nameW), 30.0);
        if (!_archiveEncPill.hidden) {
            CGFloat ew = 76.0;
            _archiveEncPill.frame = NSMakeRect(pad + nameW + 10.0, y + 10.0, ew, 22.0);
        }
        _archiveMetaLabel.frame = NSMakeRect(pad, y + 36.0, leftMax, 18.0);

        _ratioTube.frame = NSMakeRect(pad, y + 66.0, bw, 8.0);
        y += 84.0;

        _browseDivider.frame = NSMakeRect(pad, y, bw, 1.0);
        y += 11.0;

        /* Clean Action Row with SF Symbols */
        _extractAllBtn.frame = NSMakeRect(pad, y, 124.0, 32.0);
        _extractSelBtn.frame = NSMakeRect(pad + 132.0, y, 150.0, 32.0);
        _testBtn.frame       = NSMakeRect(pad + 290.0, y, 134.0, 32.0);
        _addFilesBtn.frame   = NSMakeRect(pad + 432.0, y, 112.0, 32.0);

        CGFloat searchW = MAX(180.0, MIN(248.0, bw - 560.0));
        _searchPill.frame = NSMakeRect(W - pad - searchW, y + 1.0, searchW, 30.0);
        y += 42.0;

        if (!_noticeBanner.hidden) {
            _noticeBanner.frame = NSMakeRect(pad, y, bw, 32.0);
            y += 40.0;
        }

        NSRect areaRect = NSMakeRect(pad, y, bw, MAX(120.0, contentH - y));
        _tableScroll.hidden = _mapMode;
        _treemapView.hidden = !_mapMode;
        _tableScroll.frame = areaRect;
        _treemapView.frame = areaRect;
        CGFloat cardW = 304.0;
        CGFloat cardH = 144.0;
        _tileDetailCard.frame = NSMakeRect(NSMaxX(areaRect) - cardW - 14.0,
                                           NSMaxY(areaRect) - cardH - 14.0,
                                           cardW, cardH);
        _tileDetailCard.hidden = (!_mapMode || _tileDetailCard.entry == nil);

        /* Auto-hide PACKED & RATIO when NO entry reports packed_size > 0! */
        NSTableColumn *pathCol   = [_browseTable tableColumnWithIdentifier:@"path"];
        NSTableColumn *sizeCol   = [_browseTable tableColumnWithIdentifier:@"size"];
        NSTableColumn *packedCol = [_browseTable tableColumnWithIdentifier:@"packed"];
        NSTableColumn *ratioCol  = [_browseTable tableColumnWithIdentifier:@"ratio"];
        NSTableColumn *flagsCol  = [_browseTable tableColumnWithIdentifier:@"flags"];

        BOOL showPacked = _currentArchiveHasPacked;
        packedCol.hidden = !showPacked;
        ratioCol.hidden  = !showPacked;

        sizeCol.width = 96.0;
        flagsCol.width = 104.0;
        CGFloat usedCols = sizeCol.width + flagsCol.width + (showPacked ? (96.0 + 84.0) : 0.0) + 18.0;
        pathCol.width = MAX(220.0, bw - usedCols);
    }
    [self applyUiChromeVisibility];
}

/* ============================================================================
 * Per-Format Control State Matrix & Live Security Validation
 * ========================================================================== */

- (BOOL)isToolAvailable:(int32_t)toolId {
    if (toolId < 0) return YES;
    return (_toolMask & (1u << (uint32_t)toolId)) != 0;
}

- (void)updateControlsForFormatAndValidation {
    const BldFormatMeta *m = find_format_meta(_selectedFormat);
    int32_t stop = (int32_t)_levelSlider.stopValue;
    _formatButton.formatTitle = [NSString stringWithUTF8String:m->title];
    _formatButton.shortcutChip = (m->shortcut_label && m->shortcut_label[0] != '\0')
        ? [NSString stringWithUTF8String:m->shortcut_label] : @"";
    [_formatButton setNeedsDisplay:YES];

    _methodValLabel.stringValue = level_stop_name(stop);
    _backendPill.stringValue = level_backend_label(m->fmt, stop);
    _dropZone.formatExt = [NSString stringWithUTF8String:m->ext];

    for (NSUInteger i = 0; i < _sliderTickLabels.count; i++) {
        BOOL active = ((int32_t)i == stop);
        _sliderTickLabels[i].textColor = active ? COL_TEXT_PRIMARY : COL_TEXT_TERTIARY;
        _sliderTickLabels[i].font = [NSFont systemFontOfSize:12.0 weight:(active ? NSFontWeightSemibold : NSFontWeightRegular)];
    }

    _levelSlider.enabled = (m->supports_level != 0);
    [_levelSlider setNeedsDisplay:YES];
    _excludeMacCheckbox.enabled = (m->supports_mac_meta != 0);

    /* Split field validation */
    BOOL splitAllowed = (m->supports_split != 0);
    _splitWell.enabled = splitAllowed;
    uint64_t splitBytes = 0;
    NSString *splitErr = nil;
    int32_t splitRc = 0;
    if (splitAllowed) {
        splitRc = parse_split_input(_splitWell.input.stringValue, &splitBytes, &splitErr);
        if (splitRc < 0) {
            _splitHintLabel.stringValue = splitErr ?: @"Invalid split size";
            _splitHintLabel.textColor = COL_ERROR;
            _splitWell.state = 2;
        } else if (splitRc > 0 && m->supports_split == 2) {
            _splitHintLabel.stringValue = @"Raw byte split (.001/.002) — rejoin before extract";
            _splitHintLabel.textColor = COL_WARNING;
            _splitWell.state = 1;
        } else if (splitRc > 0 && m->supports_split == 1) {
            _splitHintLabel.stringValue = [NSString stringWithFormat:@"Split into %@ parts", format_bytes_str(splitBytes)];
            _splitHintLabel.textColor = COL_TEXT_SECONDARY;
            _splitWell.state = 0;
        } else {
            _splitHintLabel.stringValue = @"";
            _splitWell.state = 0;
        }
    } else {
        _splitHintLabel.stringValue = @"Split not supported for this format";
        _splitHintLabel.textColor = COL_TEXT_TERTIARY;
        _splitWell.state = 0;
    }

    /* Password & AES-256 fail-closed validation */
    BOOL fmtSupportsEnc = (m->enc_mode != BLD_ENC_NONE);
    BOOL toolMissingFor7z = (m->fmt == BLD_FMT_7Z && ![self isToolAvailable:BLD_TOOL_7ZZ]);
    BOOL pwEnabled = fmtSupportsEnc && !toolMissingFor7z;

    _pwWell.enabled = pwEnabled;
    _repeatWell.enabled = pwEnabled;

    NSString *pw = _pwWell.input.stringValue ?: @"";
    NSString *rp = _repeatWell.input.stringValue ?: @"";
    BOOL pwValid = YES;

    if (!fmtSupportsEnc) {
        _pwHintLabel.stringValue = @"";
        _aesNoteLabel.stringValue = [NSString stringWithUTF8String:m->enc_note ?: ""];
        _aesNoteLabel.textColor = COL_TEXT_DIS_SUB;
        _aesCheckbox.enabled = NO;
        _aesCheckbox.state = NSControlStateValueOff;
        _pwWell.state = 0;
        _repeatWell.state = 0;
    } else if (toolMissingFor7z) {
        _pwHintLabel.stringValue = @"Encrypted .7z requires 7zz (brew install sevenzip)";
        _pwHintLabel.textColor = COL_WARNING;
        _aesNoteLabel.stringValue = @"Fail-closed: libarchive ignores .7z passphrases";
        _aesNoteLabel.textColor = COL_WARNING;
        _aesCheckbox.enabled = NO;
        _aesCheckbox.state = NSControlStateValueOff;
        _pwWell.state = 0;
        _repeatWell.state = 0;
    } else {
        if (pw.length == 0) {
            _aesNoteLabel.stringValue = @"Add password to enable";
            _aesNoteLabel.textColor = COL_TEXT_DIS_SUB;
        } else {
            _aesNoteLabel.stringValue = [NSString stringWithUTF8String:m->enc_note ?: ""];
            _aesNoteLabel.textColor = COL_TEXT_TERTIARY;
        }

        if (pw.length > 0 && (int32_t)pw.length < m->min_pw_len) {
            _pwHintLabel.stringValue = [NSString stringWithFormat:@"Minimum %d characters required for %s", m->min_pw_len, m->title];
            _pwHintLabel.textColor = COL_ERROR;
            _pwWell.state = 2;
            _repeatWell.state = 0;
            pwValid = NO;
        } else if (pw.length > 0 && rp.length > 0 && ![pw isEqualToString:rp]) {
            _pwHintLabel.stringValue = @"Passwords do not match";
            _pwHintLabel.textColor = COL_ERROR;
            _pwWell.state = 0;
            _repeatWell.state = 2;
            pwValid = NO;
        } else if (pw.length > 0 && rp.length == 0) {
            _pwHintLabel.stringValue = @"Repeat password to confirm";
            _pwHintLabel.textColor = COL_WARNING;
            _pwWell.state = 0;
            _repeatWell.state = 1;
            pwValid = NO;
        } else {
            _pwHintLabel.stringValue = @"";
            _pwWell.state = 0;
            _repeatWell.state = 0;
        }

        BOOL aesEnable = (pw.length > 0 && pwValid);
        _aesCheckbox.enabled = aesEnable;
        if (!aesEnable) {
            _aesCheckbox.state = NSControlStateValueOff;
        } else if (m->fmt == BLD_FMT_AEA || m->fmt == BLD_FMT_DMG) {
            _aesCheckbox.state = NSControlStateValueOn;
        }
        if (pw.length > 0 && pwValid && _aesCheckbox.state != NSControlStateValueOn) {
            _pwHintLabel.stringValue = @"Enable AES-256 or clear password before compressing";
            _pwHintLabel.textColor = COL_ERROR;
            pwValid = NO;
        }
    }

    /* Staged drop vessel summary */
    if (_stagedPaths.count > 0) {
        _dropZone.hasFiles = YES;
        _dropZone.displayBytes = _stagedTotalBytes;
        _dropZone.segments = [_stagedBreakdown copy];
        NSString *firstName = _stagedPaths.firstObject.lastPathComponent;
        if (_stagedPaths.count == 1) {
            _dropZone.subText = [NSString stringWithFormat:@"%@ · hover bar to inspect", firstName];
        } else {
            _dropZone.subText = [NSString stringWithFormat:@"%lu items · %@ · hover bar to inspect",
                                 (unsigned long)_stagedPaths.count, firstName];
        }
    } else {
        _dropZone.hasFiles = NO;
        _dropZone.displayBytes = 0;
        _dropZone.segments = @[];
        _dropZone.subText = @"or drop an archive to browse · Click to choose";
    }
    [_dropZone setNeedsDisplay:YES];

    /* Primary CTA state */
    if (_busy) {
        _primaryBtn.btnStyle = BLD_BTN_DANGER;
        _primaryBtn.symbolName = @"stop.fill";
        _primaryBtn.title = @"Cancel";
        _primaryBtn.enabled = YES;
    } else {
        _primaryBtn.btnStyle = BLD_BTN_PRIMARY;
        _primaryBtn.symbolName = @"archivebox.fill";
        _primaryBtn.title = @"Compress";
        BOOL ok = (splitRc >= 0) && pwValid;
        if (m->fmt == BLD_FMT_AEA && pw.length == 0) {
            ok = NO;
            _pwHintLabel.stringValue = @"AEA requires a password (17+ chars)";
            _pwHintLabel.textColor = COL_WARNING;
        }
        _primaryBtn.enabled = ok;
    }

    /* Browse Action Buttons */
    BOOL hasArchive = (_currentArchivePath.length > 0);
    _extractAllBtn.enabled = hasArchive && !_busy;
    _extractSelBtn.enabled = hasArchive && !_busy && (_browseTable.selectedRowIndexes.count > 0);
    _testBtn.enabled = hasArchive && !_busy;
    _addFilesBtn.enabled = hasArchive && !_busy;
    [self relayoutViews];
}

/* ============================================================================
 * Missing Tool Popover (brew install + Copy + Re-check)
 * ========================================================================== */

- (void)showMissingToolPopoverForMeta:(const BldFormatMeta *)m relativeTo:(NSView *)anchor {
    if (_toolPopover.shown) [_toolPopover close];

    NSString *fmtName = [NSString stringWithUTF8String:m->title];
    NSString *brewCmd = [NSString stringWithUTF8String:m->brew_cmd ?: "brew install sevenzip"];

    NSViewController *vc = [[NSViewController alloc] init];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 326, 162)];
    v.wantsLayer = YES;
    v.layer.backgroundColor = COL_BG_ELEVATED.CGColor;
    vc.view = v;

    NSTextField *hdr = [self makeLabel:[NSString stringWithFormat:@"%@ requires an optional tool", fmtName]
                                  size:13.0 weight:NSFontWeightSemibold color:COL_WARNING align:NSTextAlignmentLeft];
    hdr.frame = NSMakeRect(16, 128, 294, 18);
    [v addSubview:hdr];

    NSTextField *sub = [NSTextField wrappingLabelWithString:@"Install via Homebrew to keep bld tiny, or use built-in ZIP (AES-256)."];
    sub.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    sub.textColor = COL_TEXT_SECONDARY;
    sub.frame = NSMakeRect(16, 86, 294, 36);
    [v addSubview:sub];

    NSTextField *cmd = [NSTextField labelWithString:[NSString stringWithFormat:@"$ %@", brewCmd]];
    cmd.font = mono_font(12.0, NSFontWeightMedium);
    cmd.textColor = COL_TEXT_PRIMARY;
    cmd.wantsLayer = YES;
    cmd.layer.backgroundColor = COL_BG_LOG.CGColor;
    cmd.layer.cornerRadius = 6.0;
    cmd.frame = NSMakeRect(16, 50, 224, 26);
    [v addSubview:cmd];

    BldActionButton *copyBtn = [[BldActionButton alloc] initWithTitle:@"Copy" symbol:nil style:BLD_BTN_PRIMARY target:self action:@selector(popoverCopyBrewCmd:)];
    copyBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
    copyBtn.frame = NSMakeRect(246, 50, 64, 26);
    copyBtn.identifier = brewCmd;
    [v addSubview:copyBtn];

    BldActionButton *recheckBtn = [[BldActionButton alloc] initWithTitle:@"Re-check Tools" symbol:@"arrow.clockwise" style:BLD_BTN_SECONDARY target:self action:@selector(recheckToolsClicked:)];
    recheckBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    recheckBtn.frame = NSMakeRect(16, 14, 134, 26);
    [v addSubview:recheckBtn];

    BldActionButton *useZipBtn = [[BldActionButton alloc] initWithTitle:@"Use ZIP" symbol:nil style:BLD_BTN_GHOST target:self action:@selector(popoverSwitchToZip:)];
    useZipBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    useZipBtn.frame = NSMakeRect(232, 14, 78, 26);
    [v addSubview:useZipBtn];

    _toolPopover = [[NSPopover alloc] init];
    _toolPopover.contentViewController = vc;
    _toolPopover.behavior = NSPopoverBehaviorTransient;
    [_toolPopover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
}

- (void)popoverCopyBrewCmd:(NSButton *)sender {
    NSString *cmd = sender.identifier ?: @"";
    if (cmd.length == 0) return;
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:cmd forType:NSPasteboardTypeString];
    sender.title = @"Copied";
    [self appendLogLevel:@"INFO" message:[NSString stringWithFormat:@"Copied install command: %@", cmd]];
}

- (void)popoverSwitchToZip:(id)sender {
    (void)sender;
    [_toolPopover close];
    _selectedFormat = BLD_FMT_ZIP;
    _lastValidFormat = BLD_FMT_ZIP;
    [self populateFormatMenu];
    [self updateControlsForFormatAndValidation];
}

- (void)recheckToolsClicked:(id)sender {
    (void)sender;
    _toolMask = bld_gui_probe_tool_mask();
    [self populateFormatMenu];
    [self updateControlsForFormatAndValidation];
    [self appendLogLevel:@"INFO" message:[NSString stringWithFormat:@"Re-checked tools: mask=0x%x", _toolMask]];
    [_toolPopover close];
}

/* ============================================================================
 * View Mode, Map Toggle & Logs Drawer Transitions
 * ========================================================================== */

- (CGFloat)baseWindowHeightForBrowse:(BOOL)browse {
    CGFloat h = browse ? kBrowseH : kCompressH;
    if (_logOpen) h += kLogH;
    if ([self shouldShowProgressBar] && !browse) h += (kProgressBarH + 12.0);
    return h;
}

- (void)setBrowseMode:(BOOL)browse animated:(BOOL)animated {
    _browseMode = browse;
    [_modeSwitcher setSelectedIndex:(browse ? 1 : 0) animated:animated];
    CGFloat targetW = browse ? kBrowseW : kCompressW;
    CGFloat targetH = [self baseWindowHeightForBrowse:browse];
    _window.minSize = browse ? NSMakeSize(720, 480) : NSMakeSize(420, 560);

    NSRect cur = _window.frame;
    CGFloat newX = cur.origin.x + (cur.size.width - targetW) * 0.5;
    CGFloat newY = cur.origin.y + (cur.size.height - targetH);
    NSRect dst = NSMakeRect(newX, newY, targetW, targetH);

    [self wakeAnimationForSeconds:0.6];
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (animated && !reduce) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.24;
            ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.16f :1.0f :0.3f :1.0f];
            [self.window.animator setFrame:dst display:YES];
        } completionHandler:^{
            [self relayoutViews];
            [self syncUniformsAndRender];
        }];
    } else {
        [_window setFrame:dst display:YES];
        [self relayoutViews];
    }
    [self updateControlsForFormatAndValidation];
}

- (void)setLogDrawerOpen:(BOOL)open animated:(BOOL)animated {
    if (_logOpen == open) return;
    _logOpen = open;
    NSRect cur = _window.frame;
    CGFloat delta = open ? kLogH : -kLogH;
    NSRect dst = NSMakeRect(cur.origin.x, cur.origin.y - delta, cur.size.width, MAX(440.0, cur.size.height + delta));
    [self wakeAnimationForSeconds:0.4];
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (animated && !reduce) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.22;
            ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.16f :1.0f :0.3f :1.0f];
            [self.window.animator setFrame:dst display:YES];
        } completionHandler:^{
            [self relayoutViews];
            [self syncUniformsAndRender];
        }];
    } else {
        [_window setFrame:dst display:YES];
        [self relayoutViews];
    }
}

/* ============================================================================
 * UI Actions
 * ========================================================================== */

- (void)formatMenuItemPicked:(NSMenuItem *)sender {
    int32_t tag = (int32_t)sender.tag;
    if (tag <= 0) return;
    const BldFormatMeta *m = find_format_meta(tag);
    if (m->tool_id >= 0 && ![self isToolAvailable:m->tool_id]) {
        [self showMissingToolPopoverForMeta:m relativeTo:_formatButton];
        return;
    }
    _selectedFormat = m->fmt;
    _lastValidFormat = m->fmt;
    [self populateFormatMenu];
    [self updateControlsForFormatAndValidation];
}

- (void)formatShortcutTriggered:(NSMenuItem *)sender {
    [self formatMenuItemPicked:sender];
}

- (void)sliderChanged:(id)sender {
    (void)sender;
    [self wakeAnimationForSeconds:0.5];
    [self updateControlsForFormatAndValidation];
}

- (void)controlStateChanged:(id)sender {
    (void)sender;
    [self updateControlsForFormatAndValidation];
}

- (void)controlTextDidBeginEditing:(NSNotification *)obj {
    if (obj.object == _splitWell.input) _splitWell.focused = YES;
    else if (obj.object == _pwWell.input) _pwWell.focused = YES;
    else if (obj.object == _repeatWell.input) _repeatWell.focused = YES;
    else if (obj.object == _searchPill.input) _searchPill.focused = YES;
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    if (obj.object == _splitWell.input) _splitWell.focused = NO;
    else if (obj.object == _pwWell.input) _pwWell.focused = NO;
    else if (obj.object == _repeatWell.input) _repeatWell.focused = NO;
    else if (obj.object == _searchPill.input) _searchPill.focused = NO;
}

- (void)controlTextDidChange:(NSNotification *)obj {
    if (obj.object == _searchPill.input) {
        [self applySearchFilter];
    } else {
        [self updateControlsForFormatAndValidation];
    }
}

- (void)modeSwitcherChanged:(id)sender {
    (void)sender;
    [self setBrowseMode:(_modeSwitcher.selectedIndex == 1) animated:YES];
}

- (void)toggleModeMenu:(id)sender {
    (void)sender;
    [self setBrowseMode:!_browseMode animated:YES];
}

- (void)syncMapModeFooterAndCard {
    if (_browseMode && _mapMode) {
        [_treemapView rebuildLayout];
        if (!_tileDetailCard.entry) {
            [self setStatusMessage:@"Area shows entry size · click to inspect or extract" dotColor:COL_TEXT_DISABLED glowing:NO];
            _statusRightLabel.hidden = YES;
        }
    } else {
        _statusRightLabel.hidden = YES;
        _tileDetailCard.hidden = YES;
    }
    [self wakeAnimationForSeconds:0.6];
    [self relayoutViews];
}

- (void)listMapChanged:(id)sender {
    (void)sender;
    _mapMode = (_listMapSwitcher.selectedIndex == 1);
    [self syncMapModeFooterAndCard];
}

- (void)toggleMapMenu:(id)sender {
    (void)sender;
    if (!_browseMode) [self setBrowseMode:YES animated:YES];
    _mapMode = !_mapMode;
    [_listMapSwitcher setSelectedIndex:(_mapMode ? 1 : 0) animated:YES];
    [self syncMapModeFooterAndCard];
}

- (void)toggleLogsClicked:(id)sender {
    (void)sender;
    [self setLogDrawerOpen:!_logOpen animated:YES];
}

- (void)focusSearch:(id)sender {
    (void)sender;
    if (!_browseMode) [self setBrowseMode:YES animated:YES];
    [_window makeFirstResponder:_searchPill.input];
}

- (void)logFilterChanged:(id)sender {
    (void)sender;
    [self wakeAnimationForSeconds:0.4];
    [self refreshLogTextView];
}

- (void)copyLogClicked:(id)sender {
    (void)sender;
    NSString *txt = _logTextView.string ?: @"";
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:txt forType:NSPasteboardTypeString];
    _logCopyBtn.title = @"Copied";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.logCopyBtn.title = @"Copy";
    });
}

- (void)saveLogClicked:(id)sender {
    (void)sender;
    NSSavePanel *sp = [NSSavePanel savePanel];
    sp.nameFieldStringValue = @"bld-diagnostics.log";
    if ([sp runModal] == NSModalResponseOK && sp.URL) {
        [_logTextView.string writeToURL:sp.URL atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

- (void)clearLogClicked:(id)sender {
    (void)sender;
    [_logLines removeAllObjects];
    [self refreshLogFilterCounts];
    [self refreshLogTextView];
}

- (void)setStatusMessage:(NSString *)msg dotColor:(NSColor *)col glowing:(BOOL)glow {
    _statusLabel.stringValue = msg ?: @"";
    _statusDot.dotColor = col ?: COL_TEXT_DISABLED;
    _statusDot.glowing = glow;
}

- (void)clearStagedClicked:(id)sender {
    (void)sender;
    [_stagedPaths removeAllObjects];
    [_stagedBreakdown removeAllObjects];
    _stagedTotalBytes = 0;
    _previewProgressActive = NO;
    _shaderMode = 0u;
    _shaderProgressGoal = 0.0f;
    [self updateControlsForFormatAndValidation];
    [self setStatusMessage:@"Ready" dotColor:COL_TEXT_DISABLED glowing:NO];
    [self wakeAnimationForSeconds:0.6];
}

- (void)chooseFilesClicked:(id)sender {
    (void)sender;
    NSOpenPanel *op = [NSOpenPanel openPanel];
    op.canChooseFiles = YES;
    op.canChooseDirectories = YES;
    op.allowsMultipleSelection = YES;
    op.prompt = @"Select";
    if ([op runModal] == NSModalResponseOK && op.URLs.count > 0) {
        [self bldHandleDroppedURLs:op.URLs optionHeld:NO];
    }
}

- (void)primaryActionClicked:(id)sender {
    (void)sender;
    if (_busy) {
        [self cancelClicked:nil];
        return;
    }
    if (_stagedPaths.count == 0) {
        [self chooseFilesClicked:nil];
        return;
    }
    [self startCompressionJob];
}

- (void)cancelClicked:(id)sender {
    (void)sender;
    if (_activeProgressCtx) {
        atomic_store(&_activeProgressCtx->cancel_flag, 1);
        [self setStatusMessage:@"Cancelling…" dotColor:COL_WARNING glowing:YES];
        [self appendLogLevel:@"WARN" message:@"Cancellation requested by user"];
    }
}

/* ============================================================================
 * Living Physics & Zero-Idle-CPU Animation Engine
 * ========================================================================== */

- (void)wakeAnimationForSeconds:(double)sec {
    double until = CFAbsoluteTimeGetCurrent() + sec;
    if (until > _wakeUntilTime) _wakeUntilTime = until;
    [self startAnimationTimerIfNeeded];
}

- (void)reportProgressDone:(uint64_t)done total:(uint64_t)total name:(NSString *)name elapsedMs:(uint64_t)ms {
    if (!_busy) return;
    if (total > 0) {
        float frac = (float)fmax(0.0, fmin(1.0, (double)done / (double)total));
        _shaderProgressGoal = frac;
        if (_fluidPhase == BLD_FLUID_RISING) _fluidGoal = frac;
        double rate = (ms > 0) ? ((double)done * 1000.0 / (double)ms) : 0.0;
        _shaderVelocity = (float)fmin(1.0, rate / (150.0 * 1024.0 * 1024.0));
        NSString *msg = [NSString stringWithFormat:@"%.0f%% · %@ / %@%@",
                         frac * 100.0,
                         format_bytes_str(done),
                         format_bytes_str(total),
                         (name.length > 0 ? [NSString stringWithFormat:@"  %@", name] : @"")];
        [self setStatusMessage:msg dotColor:COL_ACCENT_DOT glowing:YES];
    } else {
        _shaderProgressGoal = -1.0f;
        _shaderProgressLevel = -1.0f;
        if (_fluidPhase == BLD_FLUID_RISING) _fluidGoal = 0.55f;
        _shaderVelocity = 0.55f;
        [self setStatusMessage:[NSString stringWithFormat:@"Working… %@", format_bytes_str(done)]
                      dotColor:COL_ACCENT_DOT glowing:YES];
    }
    [self wakeAnimationForSeconds:0.8];
}

- (BOOL)stepSimulationAndRender {
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    double now = CFAbsoluteTimeGetCurrent();
    double dt = (_lastFrameWallTime > 0.0) ? fmin(0.05, MAX(0.001, now - _lastFrameWallTime)) : (1.0 / 60.0);
    _lastFrameWallTime = now;

    BOOL alive = NO;
    uint32_t backdropMode = _shaderMode;
    float backdropProgress = (_shaderProgressGoal < 0.0f) ? -1.0f : fmaxf(0.0f, fminf(1.0f, _shaderProgressLevel));
    float backdropVelocity = _shaderVelocity;

    /* Viscous liquid spring for progress vessel: a = 46*(goal - level) - 8*v */
    if (_shaderProgressGoal >= 0.0f) {
        if (_shaderProgressLevel < 0.0f) _shaderProgressLevel = 0.0f;
        if (reduce) {
            _shaderProgressLevel = _shaderProgressGoal;
            _shaderProgressVel = 0.0f;
        } else {
            float d = _shaderProgressGoal - _shaderProgressLevel;
            if (fabsf(d) > 0.0008f || fabsf(_shaderProgressVel) > 0.003f) {
                float a = 46.0f * d - 8.0f * _shaderProgressVel;
                _shaderProgressVel += a * (float)dt;
                _shaderProgressLevel = fmaxf(0.0f, fminf(1.08f, _shaderProgressLevel + _shaderProgressVel * (float)dt));
                alive = YES;
            } else {
                _shaderProgressLevel = _shaderProgressGoal;
                _shaderProgressVel = 0.0f;
            }
        }
    }

    /* Full-window rising blood-fluid & celebration lifecycle state machine */
    if (_fluidPhase == BLD_FLUID_RISING || _fluidPhase == BLD_FLUID_FILLING) {
        _fluidPhaseElapsed += dt;
        float prevLevel = _fluidLevel;
        if (reduce) {
            _fluidLevel = _fluidGoal;
            _fluidVel = 0.0f;
        } else {
            float d = _fluidGoal - _fluidLevel;
            float stiffness = (_fluidPhase == BLD_FLUID_FILLING) ? 72.0f : 46.0f;
            float damping   = (_fluidPhase == BLD_FLUID_FILLING) ? 11.0f : 8.0f;
            if (fabsf(d) > 0.0008f || fabsf(_fluidVel) > 0.003f) {
                float a = stiffness * d - damping * _fluidVel;
                _fluidVel += a * (float)dt;
                _fluidLevel = fmaxf(0.0f, fminf(1.05f, _fluidLevel + _fluidVel * (float)dt));
                alive = YES;
            } else {
                _fluidLevel = _fluidGoal;
                _fluidVel = 0.0f;
            }
        }
        float signedVel = (dt > 0.0001) ? fmaxf(-1.0f, fminf(1.0f, (_fluidLevel - prevLevel) / (float)dt * 0.75f)) : 0.0f;
        backdropMode = 4u;
        backdropProgress = fmaxf(0.0f, fminf(1.0f, _fluidLevel));
        backdropVelocity = _previewProgressActive ? fmaxf(0.35f, _shaderVelocity) : signedVel;

        if (_fluidPhase == BLD_FLUID_FILLING && (_fluidLevel >= 0.992f || _fluidPhaseElapsed >= 0.55)) {
            _fluidPhase = BLD_FLUID_CELEBRATE;
            _fluidPhaseElapsed = 0.0;
            _fluidLevel = 1.0f;
            _fluidVel = 0.0f;
            _celebrateScale = reduce ? 1.0f : 0.88f;
            _celebrateScaleVel = 0.0f;
            _celebrateAlpha = reduce ? 1.0f : 0.0f;
            if (_logOpen) [self setLogDrawerOpen:NO animated:NO];
            [_window makeFirstResponder:_celebrationView];
        }
        alive = YES;
    } else if (_fluidPhase == BLD_FLUID_CELEBRATE) {
        if (!_celebratePreviewLocked) _fluidPhaseElapsed += dt;
        if (reduce) {
            _uiChromeAlpha = (_fluidPhaseElapsed < kCelebrateHoldSeconds || _celebratePreviewLocked) ? 0.0f : _uiChromeAlpha;
            _celebrateAlpha = 1.0f;
            _celebrateScale = 1.0f;
        } else {
            _uiChromeAlpha = fmaxf(0.0f, _uiChromeAlpha - (float)(dt / kHideUiFadeSeconds));
            _celebrateAlpha = fminf(1.0f, _celebrateAlpha + (float)(dt / 0.24));
            float sd = 1.0f - _celebrateScale;
            float sa = 260.0f * sd - 21.0f * _celebrateScaleVel;
            _celebrateScaleVel += sa * (float)dt;
            _celebrateScale += _celebrateScaleVel * (float)dt;
        }
        backdropMode = 5u;
        backdropProgress = 1.0f;
        backdropVelocity = 0.0f;
        if (!_celebratePreviewLocked && _fluidPhaseElapsed >= kCelebrateHoldSeconds) {
            _fluidPhase = BLD_FLUID_DRAINING;
            _fluidPhaseElapsed = 0.0;
        }
        alive = YES;
    } else if (_fluidPhase == BLD_FLUID_DRAINING) {
        _fluidPhaseElapsed += dt;
        _celebrateAlpha = fmaxf(0.0f, _celebrateAlpha - (float)(dt / 0.16));
        _celebrateScale = reduce ? 1.0f : fmaxf(0.95f, _celebrateScale - (float)(dt * 0.18));
        double t = fmin(1.0, _fluidPhaseElapsed / kDrainDurationSeconds);
        float ease = (float)(t * t); /* Fast ease-in drain */
        _fluidLevel = fmaxf(0.0f, 1.0f - ease);
        _fluidVel = reduce ? 0.0f : -fminf(1.0f, (float)(2.0 * t));
        backdropMode = 4u;
        backdropProgress = _fluidLevel;
        backdropVelocity = _fluidVel;
        if (t >= 1.0 || _fluidLevel <= 0.008f) {
            _fluidLevel = 0.0f;
            _fluidVel = 0.0f;
            _celebrateAlpha = 0.0f;
            _celebrateScale = 1.0f;
            _fluidPhase = BLD_FLUID_RESTORING;
            _fluidPhaseElapsed = 0.0;
            _shaderMode = 0u;
            [self relayoutViews];
        }
        alive = YES;
    } else if (_fluidPhase == BLD_FLUID_RESTORING) {
        _fluidPhaseElapsed += dt;
        _uiChromeAlpha = reduce ? 1.0f : fminf(1.0f, _uiChromeAlpha + (float)(dt / kRestoreFadeSeconds));
        backdropMode = 0u;
        backdropProgress = 0.0f;
        backdropVelocity = 0.0f;
        if (_uiChromeAlpha >= 0.998f) {
            _uiChromeAlpha = 1.0f;
            _fluidPhase = BLD_FLUID_IDLE;
            _fluidPhaseElapsed = 0.0;
            if (_pendingDoneStatusMsg.length > 0) {
                [self setStatusMessage:_pendingDoneStatusMsg dotColor:COL_SAGE glowing:NO];
                _pendingDoneStatusMsg = nil;
            }
            [self updateControlsForFormatAndValidation];
        } else {
            alive = YES;
        }
    }

    [self applyUiChromeVisibility];

    float dragRate = reduce ? 1.0f : (float)fmin(1.0, dt * 10.0);
    if (fabsf(_shaderDragTarget - _shaderDragCurrent) > 0.003f) {
        _shaderDragCurrent += (_shaderDragTarget - _shaderDragCurrent) * dragRate;
        alive = YES;
    } else {
        _shaderDragCurrent = _shaderDragTarget;
    }
    if (_shaderPulseDone > 0.0f) {
        _shaderPulseDone = fmaxf(0.0f, _shaderPulseDone - (float)(dt / 0.9));
        if (_shaderPulseDone > 0.0f) alive = YES;
    }
    if (_shaderPulseError > 0.0f) {
        _shaderPulseError = fmaxf(0.0f, _shaderPulseError - (float)(dt / 1.1));
        if (_shaderPulseError > 0.0f) alive = YES;
    }

    /* Step native UI springs */
    if ([_modeSwitcher stepAnimation:dt]) alive = YES;
    if ([_listMapSwitcher stepAnimation:dt]) alive = YES;
    if ([_logFilter stepAnimation:dt]) alive = YES;
    if ([_levelSlider stepAnimation:dt]) alive = YES;
    if ([_dropZone stepAnimation:dt]) alive = YES;
    if ([_ratioTube stepAnimation:dt]) alive = YES;
    if (_browseMode && _mapMode && [_treemapView stepAnimation:dt]) alive = YES;

    if (!reduce && (_busy || _previewProgressActive || _fluidPhase != BLD_FLUID_IDLE || (_browseMode && _mapMode) || now < _wakeUntilTime)) {
        _shaderTime = fmodf(_shaderTime + (float)dt, 8.0f);
        alive = YES;
    }

    BldShaderUniforms bgU = {0};
    bgU.pointer_uv[0] = (float)_pointerUV.x;
    bgU.pointer_uv[1] = (float)_pointerUV.y;
    bgU.time = reduce ? 0.0f : _shaderTime;
    bgU.progress = backdropProgress;
    bgU.velocity = backdropVelocity;
    bgU.drag_amount = _shaderDragCurrent;
    bgU.pulse_done = _shaderPulseDone;
    bgU.pulse_error = _shaderPulseError;
    bgU.reduce_motion = reduce ? 1.0f : 0.0f;
    bgU.mode = backdropMode;

    BldShaderUniforms barU = bgU;
    barU.mode = (_shaderMode >= 4u) ? 1u : _shaderMode;
    barU.progress = (_shaderProgressGoal < 0.0f) ? -1.0f : fmaxf(0.0f, fminf(1.0f, _shaderProgressLevel));
    barU.velocity = fmaxf(0.0f, _shaderVelocity);

    _backdropView.uniforms = bgU;
    _progressView.uniforms = barU;
    [_backdropView renderFrame];
    if (!_progressView.hidden) [_progressView renderFrame];

    return alive || _busy || _previewProgressActive || (_fluidPhase != BLD_FLUID_IDLE) || (!reduce && _browseMode && _mapMode) || (now < _wakeUntilTime);
}

- (void)syncUniformsAndRender {
    (void)[self stepSimulationAndRender];
}

- (void)startAnimationTimerIfNeeded {
    if (_animTimer) return;
    _lastFrameWallTime = CFAbsoluteTimeGetCurrent();
    __weak BldAppController *weakSelf = self;
    _animTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0 / 60.0)
                                                 repeats:YES
                                                   block:^(NSTimer *timer) {
        BldAppController *s = weakSelf;
        if (!s || !s.window.visible) {
            [timer invalidate];
            if (s) s.animTimer = nil;
            return;
        }
        BOOL keepGoing = [s stepSimulationAndRender];
        if (!keepGoing) {
            /* Zero-idle-CPU: sleep timer completely once settled! */
            [timer invalidate];
            s.animTimer = nil;
        }
    }];
    [[NSRunLoop mainRunLoop] addTimer:_animTimer forMode:NSRunLoopCommonModes];
}

/* ============================================================================
 * Background Worker: Compress (preserving ALL fail-closed security invariants!)
 * ========================================================================== */

- (NSString *)defaultOutputPathForInputs:(NSArray<NSString *> *)inputs format:(int32_t)fmt {
    const BldFormatMeta *m = find_format_meta(fmt);
    NSString *ext = [NSString stringWithUTF8String:m->ext];
    NSString *first = inputs.firstObject;
    NSString *dir = first.stringByDeletingLastPathComponent;
    NSString *base = first.lastPathComponent;
    if (inputs.count > 1) {
        base = dir.lastPathComponent.length > 0 ? dir.lastPathComponent : @"Archive";
    } else {
        BOOL isDir = NO;
        [[NSFileManager defaultManager] fileExistsAtPath:first isDirectory:&isDir];
        if (!isDir && base.pathExtension.length > 0) base = base.stringByDeletingPathExtension;
    }
    NSString *candidate = [dir stringByAppendingPathComponent:[base stringByAppendingString:ext]];
    NSFileManager *fm = [NSFileManager defaultManager];
    int idx = 2;
    while ([fm fileExistsAtPath:candidate] && idx < 1000) {
        candidate = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %d%@", base, idx++, ext]];
    }
    return candidate;
}

- (void)startCompressionJob {
    const BldFormatMeta *m = find_format_meta(_selectedFormat);
    int32_t fmt = m->fmt;
    int32_t level = (int32_t)_levelSlider.stopValue;
    BOOL stripMac = (_excludeMacCheckbox.state == NSControlStateValueOn);
    BOOL verifyAfter = (_verifyCheckbox.state == NSControlStateValueOn);
    BOOL moveTrash = (_trashCheckbox.state == NSControlStateValueOn);
    BOOL separate = (_separateCheckbox.state == NSControlStateValueOn);
    BOOL useAes = (_aesCheckbox.state == NSControlStateValueOn);
    NSString *rawPw = _pwWell.input.stringValue ?: @"";
    if (rawPw.length > 0 && !useAes) {
        [self setStatusMessage:@"Password entered but AES-256 unchecked — refusing unencrypted write" dotColor:COL_ERROR glowing:YES];
        _pwHintLabel.stringValue = @"Enable AES-256 or clear password before compressing";
        _pwHintLabel.textColor = COL_ERROR;
        _shaderPulseError = 1.0f;
        _shaderMode = 3u;
        [self appendLogLevel:@"ERR" message:@"Refused unencrypted write while password field is non-empty"];
        [self wakeAnimationForSeconds:1.2];
        [self relayoutViews];
        return;
    }
    NSString *pw = (rawPw.length > 0 && useAes) ? [rawPw copy] : nil;

    uint64_t splitBytes = 0;
    NSString *splitErr = nil;
    int32_t splitRc = (m->supports_split != 0)
        ? parse_split_input(_splitWell.input.stringValue, &splitBytes, &splitErr)
        : 0;
    if (splitRc < 0) {
        [self setStatusMessage:(splitErr ?: @"Invalid split size") dotColor:COL_ERROR glowing:YES];
        _shaderPulseError = 1.0f;
        _shaderMode = 3u;
        [self wakeAnimationForSeconds:1.2];
        return;
    }

    NSArray<NSString *> *inputs = [_stagedPaths copy];
    if (inputs.count == 0) return;

    NSMutableArray<NSValue *> *identities = [NSMutableArray array];
    for (NSString *p in inputs) {
        bld_file_identity ident = {0};
        bld_file_lstat_identity(p.UTF8String, &ident);
        [identities addObject:[NSValue valueWithBytes:&ident objCType:@encode(bld_file_identity)]];
    }

    NSString *singleOut = nil;
    if (!separate) {
        NSSavePanel *sp = [NSSavePanel savePanel];
        NSString *defPath = [self defaultOutputPathForInputs:inputs format:fmt];
        sp.directoryURL = [NSURL fileURLWithPath:defPath.stringByDeletingLastPathComponent];
        sp.nameFieldStringValue = defPath.lastPathComponent;
        if ([sp runModal] != NSModalResponseOK || !sp.URL) return;
        singleOut = sp.URL.path;
    }

    _busy = YES;
    _previewProgressActive = NO;
    _celebratePreviewLocked = NO;
    _fluidPhase = BLD_FLUID_RISING;
    _fluidPhaseElapsed = 0.0;
    _fluidGoal = 0.04f;
    _fluidLevel = 0.0f;
    _fluidVel = 0.0f;
    _shaderMode = 4u;
    _shaderProgressGoal = 0.0f;
    _shaderProgressLevel = 0.0f;
    _shaderProgressVel = 0.0f;
    _shaderVelocity = 0.30f;
    _shaderPulseDone = 0.0f;
    _shaderPulseError = 0.0f;
    [self setStatusMessage:@"0% · Preparing…" dotColor:COL_ACCENT_DOT glowing:YES];
    [self updateControlsForFormatAndValidation];
    [self wakeAnimationForSeconds:2.0];

    BldJobProgressCtx *pctx = calloc(1, sizeof(BldJobProgressCtx));
    pctx->controller = self;
    atomic_init(&pctx->cancel_flag, 0);
    pctx->start_ms = now_ms_monotonic();
    _activeProgressCtx = pctx;

    NSString *cmdLog = [NSString stringWithFormat:@"create fmt=%s level=%d enc=%d items=%lu verify=%d split=%llu",
                        m->title, level, pw ? m->enc_mode : 0, (unsigned long)inputs.count,
                        verifyAfter ? 1 : 0, (unsigned long long)splitBytes];
    [self appendLogLevel:@"EXEC" message:scrub_secret(cmdLog, pw)];

    dispatch_async(_workerQueue, ^{
        uint64_t t0 = now_ms_monotonic();
        int32_t finalRc = BLD_OK;
        uint64_t totalOutBytes = 0;
        int32_t trashedCount = 0;
        NSString *lastOut = singleOut;

        NSUInteger batchCount = separate ? inputs.count : 1;
        for (NSUInteger bi = 0; bi < batchCount; bi++) {
            NSArray<NSString *> *batchInputs = separate ? @[inputs[bi]] : inputs;
            NSString *outPath = separate
                ? [self defaultOutputPathForInputs:batchInputs format:fmt]
                : singleOut;
            lastOut = outPath;

            const char **cInputs = calloc(batchInputs.count, sizeof(const char *));
            for (NSUInteger i = 0; i < batchInputs.count; i++) cInputs[i] = batchInputs[i].UTF8String;

            bld_create_opts opts = {0};
            opts.format = fmt;
            opts.level = level;
            opts.encrypt_mode = pw ? m->enc_mode : BLD_ENC_NONE;
            opts.strip_mac_metadata = stripMac ? 1 : 0;
            /* Run explicit bld_archive_verify below so verifyPassed is strictly measured. */
            opts.verify_after = 0;
            opts.password = pw ? pw.UTF8String : NULL;
            opts.progress_cb = worker_progress_cb;
            opts.progress_ctx = pctx;

            bld_archive_stats stats = {0};
            int32_t rc = bld_archive_create(outPath.UTF8String, cInputs, batchInputs.count, &opts, &stats);
            free(cInputs);

            totalOutBytes += stats.packed_bytes;

            BOOL verifyPassed = NO;
            if (rc == BLD_OK && verifyAfter) {
                bld_archive_stats vstats = {0};
                int32_t vrc = bld_archive_verify(outPath.UTF8String, fmt,
                                                 pw ? pw.UTF8String : NULL,
                                                 worker_progress_cb, pctx, &vstats);
                if (vrc == BLD_OK) verifyPassed = YES;
                else rc = vrc;
            }

            BOOL partsClosed = YES;
            if (rc == BLD_OK && splitBytes > 0 && m->supports_split != 0) {
                uint32_t parts = 0;
                int32_t src = bld_split_file(outPath.UTF8String, splitBytes, outPath.UTF8String,
                                             &parts, worker_progress_cb, pctx);
                if (src == BLD_OK) {
                    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
                } else {
                    rc = src;
                    partsClosed = NO;
                }
            }

            if (rc != BLD_OK) {
                finalRc = rc;
                break;
            }

            BOOL canTrash = NO;
            if (moveTrash) {
                if (bld_gui_core_decide_trash) {
                    canTrash = bld_gui_core_decide_trash(rc, partsClosed ? 1 : 0, verifyAfter ? 1 : 0, verifyPassed ? 1 : 0) != 0;
                } else {
                    canTrash = (rc == BLD_OK && partsClosed && (!verifyAfter || verifyPassed));
                }
            }
            if (canTrash) {
                for (NSUInteger i = 0; i < batchInputs.count; i++) {
                    NSUInteger idIdx = separate ? bi : i;
                    bld_file_identity ident = {0};
                    [identities[idIdx] getValue:&ident];
                    if (bld_trash_if_unchanged(batchInputs[i].UTF8String, &ident) == BLD_OK) {
                        trashedCount++;
                    }
                }
            }
        }

        uint64_t elapsed = now_ms_monotonic() - t0;
        char errBuf[512] = {0};
        if (finalRc != BLD_OK) bld_diag_last_error(errBuf, sizeof(errBuf));
        NSString *errMsg = scrub_secret(
            errBuf[0] ? [NSString stringWithUTF8String:errBuf] : [NSString stringWithUTF8String:bld_err_name(finalRc)],
            pw
        );

        dispatch_async(dispatch_get_main_queue(), ^{
            self.activeProgressCtx = NULL;
            free(pctx);
            self.busy = NO;
            self.shaderVelocity = 0.0f;

            if (finalRc == BLD_OK) {
                struct stat st;
                uint64_t diskSize = (lastOut && stat(lastOut.UTF8String, &st) == 0) ? (uint64_t)st.st_size : totalOutBytes;
                uint64_t origBytes = self.stagedTotalBytes;
                self.shaderProgressGoal = 1.0f;
                self.shaderMode = 5u;
                self.shaderPulseDone = 1.0f;

                /* Populate big centered completion celebration overlay */
                double elapsedSec = (double)elapsed / 1000.0;
                self.celebrationView.sizeText = format_bytes_str(diskSize);
                self.celebrationView.timeText = [NSString stringWithFormat:@"%.1f s", elapsedSec];
                if (origBytes > 0 && diskSize <= origBytes) {
                    double pct = (1.0 - (double)diskSize / (double)origBytes) * 100.0;
                    NSString *detail = [NSString stringWithFormat:@"%@ → %@ · %.1f%% saved",
                                        format_bytes_str(origBytes), format_bytes_str(diskSize), pct];
                    if (trashedCount > 0) detail = [detail stringByAppendingFormat:@" · moved %d to Trash", trashedCount];
                    self.celebrationView.detailText = detail;
                } else {
                    self.celebrationView.detailText = lastOut.lastPathComponent ?: @"Compression complete";
                }
                [self.celebrationView setNeedsDisplay:YES];

                NSString *doneMsg = trashedCount > 0
                    ? [NSString stringWithFormat:@"Created %@ · %@ · moved %d to Trash", lastOut.lastPathComponent, format_bytes_str(diskSize), trashedCount]
                    : [NSString stringWithFormat:@"Created %@ · %@", lastOut.lastPathComponent ?: @"archive", format_bytes_str(diskSize)];
                self.pendingDoneStatusMsg = doneMsg;
                [self setStatusMessage:doneMsg dotColor:COL_SAGE glowing:NO];
                [self appendLogLevel:@"OK" message:[NSString stringWithFormat:@"Created %@ (%@ · %llums · trashed=%d)",
                                                    lastOut.lastPathComponent ?: @"archive",
                                                    format_bytes_str(diskSize),
                                                    (unsigned long long)elapsed,
                                                    trashedCount]];
                if (trashedCount > 0) {
                    [self.stagedPaths removeAllObjects];
                    [self.stagedBreakdown removeAllObjects];
                    self.stagedTotalBytes = 0;
                }

                BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
                if (reduce) {
                    self.fluidPhase = BLD_FLUID_CELEBRATE;
                    self.fluidPhaseElapsed = 0.0;
                    self.fluidLevel = 1.0f;
                    self.uiChromeAlpha = 0.0f;
                    self.celebrateAlpha = 1.0f;
                    self.celebrateScale = 1.0f;
                    if (self.logOpen) [self setLogDrawerOpen:NO animated:NO];
                    [self applyUiChromeVisibility];
                } else {
                    self.fluidPhase = BLD_FLUID_FILLING;
                    self.fluidPhaseElapsed = 0.0;
                    self.fluidGoal = 1.0f;
                }
            } else {
                self.shaderMode = 3u;
                self.shaderPulseError = 1.0f;
                if (self.fluidPhase != BLD_FLUID_IDLE) {
                    self.fluidPhase = BLD_FLUID_DRAINING;
                    self.fluidPhaseElapsed = 0.0;
                }
                [self setStatusMessage:errMsg dotColor:COL_ERROR glowing:YES];
                [self appendLogLevel:@"ERR" message:[NSString stringWithFormat:@"Compress failed rc=%d (%s): %@",
                                                     finalRc, bld_err_name(finalRc), errMsg]];
            }
            [self updateControlsForFormatAndValidation];
            [self wakeAnimationForSeconds:3.0];
        });
    });
}

/* ============================================================================
 * Browse Archive Loading, Filtering & Actions
 * ========================================================================== */

- (void)openArchiveToBrowse:(NSString *)path password:(NSString *)pw {
    if (!path || path.length == 0) return;
    int32_t fmt = detect_format_path(path);
    _currentArchivePath = path;
    _currentArchiveFmt = fmt;
    _currentArchivePassword = pw;
    struct stat st;
    _currentArchiveFileSize = (stat(path.UTF8String, &st) == 0) ? (uint64_t)st.st_size : 0;

    if (!_browseMode) [self setBrowseMode:YES animated:YES];
    _archiveNameLabel.stringValue = path.lastPathComponent;
    _archiveMetaLabel.stringValue = @"Loading entries…";
    _archiveEncPill.hidden = YES;
    _heroMetricLabel.stringValue = @"—";
    _heroMetricSub.stringValue = @"scanning";
    _busy = YES;
    _shaderMode = 1u;
    _shaderProgressGoal = -1.0f;
    _shaderProgressLevel = -1.0f;
    [self setStatusMessage:[NSString stringWithFormat:@"Reading %@…", path.lastPathComponent] dotColor:COL_ACCENT_DOT glowing:YES];
    [self appendLogLevel:@"EXEC" message:[NSString stringWithFormat:@"list %@ (fmt=%d)", path.lastPathComponent, fmt]];
    [self wakeAnimationForSeconds:1.0];

    dispatch_async(_workerQueue, ^{
        uint64_t t0 = now_ms_monotonic();
        NSMutableArray<BldBrowseEntry *> *entries = [NSMutableArray array];
        BldListCallbackCtx lctx = { .entries = entries, .unsafe_count = 0 };
        bld_archive_stats stats = {0};
        int32_t rc = bld_archive_list(path.UTF8String, fmt, pw ? pw.UTF8String : NULL,
                                      browse_entry_trampoline, &lctx, &stats);
        uint64_t elapsed = now_ms_monotonic() - t0;
        char errBuf[512] = {0};
        if (rc != BLD_OK) bld_diag_last_error(errBuf, sizeof(errBuf));
        NSString *errMsg = scrub_secret(
            errBuf[0] ? [NSString stringWithUTF8String:errBuf] : [NSString stringWithUTF8String:bld_err_name(rc)],
            pw
        );

        BOOL anyPacked = NO;
        int64_t maxSz = 0;
        uint64_t sumPackedEntries = 0;
        for (BldBrowseEntry *e in entries) {
            if (!e.isDir && e.size > maxSz) maxSz = e.size;
            if (!e.isDir && e.packedSize > 0) {
                anyPacked = YES;
                sumPackedEntries += (uint64_t)e.packedSize;
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            self.shaderVelocity = 0.0f;

            if (rc == BLD_ERR_BAD_PASSWORD && !pw) {
                [self promptPasswordAndRetryBlock:^(NSString *entered) {
                    [self openArchiveToBrowse:path password:entered];
                }];
                self.shaderProgressGoal = 0.0f;
                self.shaderMode = 0u;
                [self setStatusMessage:@"Password required" dotColor:COL_WARNING glowing:NO];
                [self updateControlsForFormatAndValidation];
                return;
            }

            if (rc != BLD_OK) {
                self.shaderMode = 3u;
                self.shaderPulseError = 1.0f;
                [self setStatusMessage:errMsg dotColor:COL_ERROR glowing:YES];
                self.archiveMetaLabel.stringValue = errMsg;
                [self appendLogLevel:@"ERR" message:[NSString stringWithFormat:@"list failed rc=%d: %@", rc, errMsg]];
                [self updateControlsForFormatAndValidation];
                [self wakeAnimationForSeconds:1.2];
                return;
            }

            self.allEntries = entries;
            self.currentArchiveTotalBytes = stats.total_bytes;
            uint64_t packedBytes = (stats.packed_bytes > 0) ? stats.packed_bytes
                : ((sumPackedEntries > 0) ? sumPackedEntries : self.currentArchiveFileSize);
            self.currentArchivePackedBytes = packedBytes;
            self.currentArchiveEncryptedCount = stats.encrypted_count;
            self.currentArchiveUnsafeCount = lctx.unsafe_count;
            self.currentArchiveHasPacked = anyPacked;
            self.currentArchiveMaxEntrySize = maxSz;

            /* Hero savings band (NO 0ms debug noise!) */
            if (stats.total_bytes > 0 && packedBytes > 0 && packedBytes <= stats.total_bytes) {
                double ratio = (1.0 - (double)packedBytes / (double)stats.total_bytes) * 100.0;
                self.heroMetricLabel.stringValue = [NSString stringWithFormat:@"%.1f%%", ratio];
                self.heroMetricSub.stringValue = @"space saved";
                self.archiveMetaLabel.stringValue = [NSString stringWithFormat:@"%lu items · %@ → %@",
                                                     (unsigned long)entries.count,
                                                     format_bytes_str(stats.total_bytes),
                                                     format_bytes_str(packedBytes)];
                self.ratioTube.packedFraction = (CGFloat)((double)packedBytes / (double)stats.total_bytes);
                self.ratioTube.hasPackedData = YES;
            } else {
                self.heroMetricLabel.stringValue = format_bytes_str(stats.total_bytes);
                self.heroMetricSub.stringValue = [NSString stringWithFormat:@"%lu items", (unsigned long)entries.count];
                self.archiveMetaLabel.stringValue = [NSString stringWithFormat:@"%lu items · Archive file %@",
                                                     (unsigned long)entries.count,
                                                     format_bytes_str(self.currentArchiveFileSize)];
                self.ratioTube.packedFraction = (stats.total_bytes > 0) ? 1.0f : 0.0f;
                self.ratioTube.hasPackedData = NO;
            }

            if (stats.encrypted_count > 0) {
                self.archiveEncPill.hidden = NO;
                self.archiveEncPill.stringValue = (fmt == BLD_FMT_AEA) ? @"AEA · 256" : @"AES-256";
            } else {
                self.archiveEncPill.hidden = YES;
            }

            if (lctx.unsafe_count > 0) {
                self.noticeBanner.hidden = NO;
                self.noticeBanner.isDanger = YES;
                self.noticeBanner.text = [NSString stringWithFormat:
                    @"%llu unsafe path(s) detected (Zip Slip / traversal). Extraction will block them.",
                    (unsigned long long)lctx.unsafe_count];
                [self.noticeBanner setNeedsDisplay:YES];
            } else if (is_format_streaming_code(fmt)) {
                self.noticeBanner.hidden = NO;
                self.noticeBanner.isDanger = NO;
                self.noticeBanner.text = @"Streaming format: browsing scans sequentially; single-file extract reads from start.";
                [self.noticeBanner setNeedsDisplay:YES];
            } else {
                self.noticeBanner.hidden = YES;
            }

            if (self.previewProgressActive) {
                self.shaderMode = 1u;
            } else {
                self.shaderProgressGoal = 1.0f;
                self.shaderMode = 2u;
                self.shaderPulseDone = 0.85f;
            }
            [self setStatusMessage:[NSString stringWithFormat:@"%lu entries loaded · %@",
                                    (unsigned long)entries.count, path.lastPathComponent]
                          dotColor:COL_SAGE glowing:NO];
            [self appendLogLevel:@"OK" message:[NSString stringWithFormat:@"Listed %@: %lu entries, %@, %llums",
                                                path.lastPathComponent, (unsigned long)entries.count,
                                                format_bytes_str(stats.total_bytes), (unsigned long long)elapsed]];
            [self applySearchFilter];
            [self updateControlsForFormatAndValidation];
            if (self.mapMode) {
                if (self.previewSelectTileIdx >= 0) {
                    [self.treemapView applyForcedSelectIndex:self.previewSelectTileIdx];
                }
                if (self.previewHoverTileIdx >= 0) {
                    [self.treemapView applyForcedHoverIndex:self.previewHoverTileIdx];
                } else {
                    [self setStatusMessage:@"Area shows entry size · click to inspect or extract" dotColor:COL_TEXT_DISABLED glowing:NO];
                    self.statusRightLabel.hidden = YES;
                }
            }
            [self wakeAnimationForSeconds:1.0];
        });
    });
}

- (void)applySearchFilter {
    NSString *q = [(_searchPill.input.stringValue ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
    if (q.length == 0) {
        _filteredEntries = [_allEntries mutableCopy];
    } else {
        NSMutableArray<BldBrowseEntry *> *hits = [NSMutableArray array];
        for (BldBrowseEntry *e in _allEntries) {
            if ([e.path.lowercaseString containsString:q]) [hits addObject:e];
        }
        _filteredEntries = hits;
    }
    [_browseTable reloadData];
    _treemapView.entries = _filteredEntries;
}

- (void)promptPasswordAndRetryBlock:(void (^)(NSString *pw))onSubmit {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Password Required";
    a.informativeText = [NSString stringWithFormat:@"Enter password for %@:", _currentArchivePath.lastPathComponent ?: @"archive"];
    NSSecureTextField *sf = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    a.accessoryView = sf;
    [a addButtonWithTitle:@"Unlock"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] == NSAlertFirstButtonReturn && sf.stringValue.length > 0) {
        onSubmit(sf.stringValue);
    }
}

- (void)extractSelectedPaths:(NSArray<NSString *> * _Nullable)selectedPaths {
    if (!_currentArchivePath || _busy) return;
    NSOpenPanel *op = [NSOpenPanel openPanel];
    op.canChooseFiles = NO;
    op.canChooseDirectories = YES;
    op.canCreateDirectories = YES;
    op.prompt = @"Extract Here";
    op.directoryURL = [NSURL fileURLWithPath:_currentArchivePath.stringByDeletingLastPathComponent];
    if ([op runModal] != NSModalResponseOK || !op.URL) return;

    NSString *destDir = op.URL.path;
    NSString *archPath = _currentArchivePath;
    int32_t fmt = _currentArchiveFmt;
    NSString *pw = _currentArchivePassword;

    _busy = YES;
    _previewProgressActive = NO;
    _shaderMode = 1u;
    _shaderProgressGoal = 0.0f;
    _shaderProgressLevel = 0.0f;
    [self setStatusMessage:@"Extracting…" dotColor:COL_ACCENT_DOT glowing:YES];
    [self updateControlsForFormatAndValidation];
    [self wakeAnimationForSeconds:1.5];

    BldJobProgressCtx *pctx = calloc(1, sizeof(BldJobProgressCtx));
    pctx->controller = self;
    atomic_init(&pctx->cancel_flag, 0);
    pctx->start_ms = now_ms_monotonic();
    _activeProgressCtx = pctx;

    [self appendLogLevel:@"EXEC" message:[NSString stringWithFormat:@"extract %@ -> %@ (selected=%lu)",
                                          archPath.lastPathComponent, destDir, (unsigned long)selectedPaths.count]];

    dispatch_async(_workerQueue, ^{
        uint64_t t0 = now_ms_monotonic();
        const char **cTargets = NULL;
        size_t tCount = 0;
        if (selectedPaths.count > 0) {
            tCount = selectedPaths.count;
            cTargets = calloc(tCount, sizeof(const char *));
            for (size_t i = 0; i < tCount; i++) cTargets[i] = selectedPaths[i].UTF8String;
        }
        bld_extract_opts opts = {0};
        opts.format = fmt;
        opts.strip_mac_metadata = 1;
        opts.overwrite = 0;
        opts.password = pw ? pw.UTF8String : NULL;
        opts.progress_cb = worker_progress_cb;
        opts.progress_ctx = pctx;
        bld_archive_stats stats = {0};
        int32_t rc = bld_archive_extract(archPath.UTF8String, destDir.UTF8String, cTargets, tCount, &opts, &stats);
        free(cTargets);
        uint64_t elapsed = now_ms_monotonic() - t0;

        char errBuf[512] = {0};
        if (rc != BLD_OK) bld_diag_last_error(errBuf, sizeof(errBuf));
        NSString *errMsg = scrub_secret(
            errBuf[0] ? [NSString stringWithUTF8String:errBuf] : [NSString stringWithUTF8String:bld_err_name(rc)],
            pw
        );

        dispatch_async(dispatch_get_main_queue(), ^{
            self.activeProgressCtx = NULL;
            free(pctx);
            self.busy = NO;
            self.shaderVelocity = 0.0f;
            if (rc == BLD_OK) {
                self.shaderProgressGoal = 1.0f;
                self.shaderMode = 2u;
                self.shaderPulseDone = 1.0f;
                [self setStatusMessage:[NSString stringWithFormat:@"Extracted %llu item(s) to %@", (unsigned long long)stats.entry_count, destDir.lastPathComponent]
                              dotColor:COL_SAGE glowing:NO];
                [self appendLogLevel:@"OK" message:[NSString stringWithFormat:@"Extracted %llu entries (%llums)", (unsigned long long)stats.entry_count, (unsigned long long)elapsed]];
            } else {
                self.shaderMode = 3u;
                self.shaderPulseError = 1.0f;
                [self setStatusMessage:errMsg dotColor:COL_ERROR glowing:YES];
                [self appendLogLevel:@"ERR" message:[NSString stringWithFormat:@"extract failed rc=%d: %@", rc, errMsg]];
            }
            [self updateControlsForFormatAndValidation];
            [self wakeAnimationForSeconds:1.2];
        });
    });
}

- (void)extractAllClicked:(id)sender { (void)sender; [self extractSelectedPaths:nil]; }

- (void)extractSelectedClicked:(id)sender {
    (void)sender;
    NSIndexSet *sel = _browseTable.selectedRowIndexes;
    if (sel.count == 0) return;
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    [sel enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        (void)stop;
        if (idx < self.filteredEntries.count) [paths addObject:self.filteredEntries[idx].path];
    }];
    [self extractSelectedPaths:paths];
}

- (void)testIntegrityClicked:(id)sender {
    (void)sender;
    if (!_currentArchivePath || _busy) return;
    NSString *archPath = _currentArchivePath;
    int32_t fmt = _currentArchiveFmt;
    NSString *pw = _currentArchivePassword;

    _busy = YES;
    _previewProgressActive = NO;
    _shaderMode = 1u;
    _shaderProgressGoal = -1.0f;
    _shaderProgressLevel = -1.0f;
    [self setStatusMessage:@"Verifying integrity…" dotColor:COL_ACCENT_DOT glowing:YES];
    [self updateControlsForFormatAndValidation];
    [self wakeAnimationForSeconds:1.5];

    BldJobProgressCtx *pctx = calloc(1, sizeof(BldJobProgressCtx));
    pctx->controller = self;
    atomic_init(&pctx->cancel_flag, 0);
    pctx->start_ms = now_ms_monotonic();
    _activeProgressCtx = pctx;

    [self appendLogLevel:@"EXEC" message:[NSString stringWithFormat:@"verify %@", archPath.lastPathComponent]];

    dispatch_async(_workerQueue, ^{
        uint64_t t0 = now_ms_monotonic();
        bld_archive_stats stats = {0};
        int32_t rc = bld_archive_verify(archPath.UTF8String, fmt, pw ? pw.UTF8String : NULL,
                                        worker_progress_cb, pctx, &stats);
        uint64_t elapsed = now_ms_monotonic() - t0;
        char errBuf[512] = {0};
        if (rc != BLD_OK) bld_diag_last_error(errBuf, sizeof(errBuf));
        NSString *errMsg = scrub_secret(
            errBuf[0] ? [NSString stringWithUTF8String:errBuf] : [NSString stringWithUTF8String:bld_err_name(rc)],
            pw
        );
        dispatch_async(dispatch_get_main_queue(), ^{
            self.activeProgressCtx = NULL;
            free(pctx);
            self.busy = NO;
            self.shaderVelocity = 0.0f;
            if (rc == BLD_OK) {
                self.shaderProgressGoal = 1.0f;
                self.shaderMode = 2u;
                self.shaderPulseDone = 1.0f;
                [self setStatusMessage:[NSString stringWithFormat:@"Integrity verified · %llu entries · CRC %08x", (unsigned long long)stats.entry_count, stats.checksum_fnv32]
                              dotColor:COL_SAGE glowing:NO];
                [self appendLogLevel:@"OK" message:[NSString stringWithFormat:@"Integrity OK: %llu entries, crc=%08x, %llums",
                                                    (unsigned long long)stats.entry_count, stats.checksum_fnv32, (unsigned long long)elapsed]];
            } else {
                self.shaderMode = 3u;
                self.shaderPulseError = 1.0f;
                [self setStatusMessage:errMsg dotColor:COL_ERROR glowing:YES];
                [self appendLogLevel:@"ERR" message:[NSString stringWithFormat:@"verify failed rc=%d: %@", rc, errMsg]];
            }
            [self updateControlsForFormatAndValidation];
            [self wakeAnimationForSeconds:1.2];
        });
    });
}

- (void)addFilesClicked:(id)sender {
    (void)sender;
    if (!_currentArchivePath) return;
    const BldFormatMeta *m = find_format_meta(_currentArchiveFmt);
    NSAlert *a = [[NSAlert alloc] init];
    a.alertStyle = NSAlertStyleWarning;
    if (is_format_streaming_code(_currentArchiveFmt) || !m->writable) {
        a.messageText = @"In-place Add Not Supported";
        a.informativeText = [NSString stringWithFormat:
            @"%@ is a streaming/read-only format and cannot add files in place. Switch to Compress view to re-create a new archive, or use ZIP.",
            _currentArchivePath.lastPathComponent];
        [a addButtonWithTitle:@"Switch to Compress"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] == NSAlertFirstButtonReturn) [self setBrowseMode:NO animated:YES];
    } else {
        a.messageText = @"Re-create Archive to Add Files";
        a.informativeText = @"For corruption safety, bld stages new archives atomically rather than mutating existing files in place. Open Compress view to add files into a new copy.";
        [a addButtonWithTitle:@"Open Compress"];
        [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] == NSAlertFirstButtonReturn) [self setBrowseMode:NO animated:YES];
    }
}

- (void)tableDoubleClicked:(id)sender {
    (void)sender;
    NSInteger row = _browseTable.clickedRow;
    if (row < 0 || row >= (NSInteger)_filteredEntries.count) return;
    BldBrowseEntry *e = _filteredEntries[(NSUInteger)row];
    if (e.isUnsafe) {
        [self appendLogLevel:@"ERR" message:[NSString stringWithFormat:@"Blocked double-click on unsafe path: %@", e.path]];
        return;
    }
    [self extractSelectedPaths:@[e.path]];
}

/* ============================================================================
 * NSTableView DataSource & Delegate (34pt card-less rows + SF Symbols!)
 * ========================================================================== */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)_filteredEntries.count;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    (void)tableView;
    BldBrowseRowView *rv = [[BldBrowseRowView alloc] init];
    if (row >= 0 && row < (NSInteger)_filteredEntries.count) {
        BldBrowseEntry *e = _filteredEntries[(NSUInteger)row];
        rv.isUnsafe = e.isUnsafe;
        if (!e.isDir && _currentArchiveMaxEntrySize > 0 && e.size > 0) {
            rv.sizeFraction = (CGFloat)((double)e.size / (double)_currentArchiveMaxEntrySize);
        } else {
            rv.sizeFraction = 0.0;
        }
    }
    return rv;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_filteredEntries.count) return nil;
    BldBrowseEntry *e = _filteredEntries[(NSUInteger)row];
    NSString *cid = tableColumn.identifier;

    if ([cid isEqualToString:@"path"]) {
        NSTableCellView *cell = [tableView makeViewWithIdentifier:@"path" owner:self];
        if (!cell) {
            cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = @"path";
            NSImageView *iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
            iv.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:iv];
            cell.imageView = iv;
            NSTextField *tf = [NSTextField labelWithString:@""];
            tf.drawsBackground = NO;
            tf.lineBreakMode = NSLineBreakByTruncatingMiddle;
            tf.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:tf];
            cell.textField = tf;
            [NSLayoutConstraint activateConstraints:@[
                [iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:12],
                [iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor constant:-1],
                [iv.widthAnchor constraintEqualToConstant:16],
                [iv.heightAnchor constraintEqualToConstant:16],
                [tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:8],
                [tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8],
                [tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor constant:-1]
            ]];
        }
        NSString *symName = symbol_name_for_entry(e.path, e.isDir, e.isSymlink, e.isEncrypted, e.isUnsafe);
        NSColor *symCol = symbol_color_for_entry(e.isDir, e.isSymlink, e.isEncrypted, e.isUnsafe);
        cell.imageView.image = bld_symbol(symName, 13.5, NSFontWeightMedium, symCol);
        cell.textField.font = [NSFont systemFontOfSize:13.0 weight:(e.isUnsafe ? NSFontWeightSemibold : NSFontWeightRegular)];
        cell.textField.textColor = e.isUnsafe ? bld_color_hex(0xff8c92, 1.0) : COL_TEXT_PRIMARY;
        cell.textField.stringValue = e.path;
        return cell;
    }

    if ([cid isEqualToString:@"flags"]) {
        NSTableCellView *cell = [tableView makeViewWithIdentifier:@"flags" owner:self];
        if (!cell) {
            cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = @"flags";
            NSTextField *tf = [NSTextField labelWithString:@""];
            tf.alignment = NSTextAlignmentCenter;
            tf.wantsLayer = YES;
            tf.layer.cornerRadius = 5.0;
            tf.drawsBackground = NO;
            tf.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:tf];
            cell.textField = tf;
            [NSLayoutConstraint activateConstraints:@[
                [tf.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
                [tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor constant:-1],
                [tf.widthAnchor constraintGreaterThanOrEqualToConstant:44],
                [tf.heightAnchor constraintEqualToConstant:20]
            ]];
        }
        NSTextField *tf = cell.textField;
        tf.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
        if (e.isUnsafe) {
            tf.stringValue = @"SLIP";
            tf.textColor = COL_ACCENT_TEXT;
            tf.layer.backgroundColor = bld_color_hex(0xd8152d, 0.18).CGColor;
        } else if (e.isEncrypted) {
            tf.stringValue = @"AES";
            tf.textColor = COL_ENCRYPTED;
            tf.layer.backgroundColor = bld_color_hex(0xff988a, 0.12).CGColor;
        } else if (e.isDir) {
            tf.stringValue = @"DIR";
            tf.textColor = COL_TEXT_SECONDARY;
            tf.layer.backgroundColor = bld_color_hex(0xffffff, 0.05).CGColor;
        } else if (e.isSymlink) {
            tf.stringValue = @"LINK";
            tf.textColor = COL_TEXT_TERTIARY;
            tf.layer.backgroundColor = bld_color_hex(0xffffff, 0.05).CGColor;
        } else {
            tf.stringValue = @"";
            tf.layer.backgroundColor = NSColor.clearColor.CGColor;
        }
        return cell;
    }

    NSTableCellView *cell = [tableView makeViewWithIdentifier:cid owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = cid;
        NSTextField *tf = [NSTextField labelWithString:@""];
        tf.drawsBackground = NO;
        tf.alignment = NSTextAlignmentRight;
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:tf];
        cell.textField = tf;
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
            [tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-10],
            [tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor constant:-1]
        ]];
    }
    NSTextField *tf = cell.textField;
    tf.font = tabular_sans_font(13.0, NSFontWeightRegular);
    if ([cid isEqualToString:@"size"]) {
        tf.textColor = COL_TEXT_BODY_SOFT;
        tf.stringValue = e.isDir ? @"—" : format_bytes_str((uint64_t)MAX(0, e.size));
    } else if ([cid isEqualToString:@"packed"]) {
        tf.textColor = COL_TEXT_SECONDARY;
        tf.stringValue = (e.isDir || e.packedSize <= 0) ? @"—" : format_bytes_str((uint64_t)e.packedSize);
    } else if ([cid isEqualToString:@"ratio"]) {
        tf.stringValue = e.ratioText;
        if (e.ratioVal >= 50.0) tf.textColor = bld_color_hex(0x6bdba0, 1.0);
        else if (e.ratioVal < 0.0 && e.ratioVal > -900.0) tf.textColor = COL_WARNING;
        else tf.textColor = COL_TEXT_TERTIARY;
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    NSInteger sel = _browseTable.selectedRow;
    if (sel >= 0 && sel < (NSInteger)_filteredEntries.count) {
        _treemapView.selectedPath = _filteredEntries[(NSUInteger)sel].path;
    } else {
        _treemapView.selectedPath = nil;
    }
    [_treemapView setNeedsDisplay:YES];
    _extractSelBtn.enabled = (_currentArchivePath.length > 0 && !_busy && _browseTable.selectedRowIndexes.count > 0);
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors {
    (void)oldDescriptors;
    NSSortDescriptor *sd = tableView.sortDescriptors.firstObject;
    if (!sd) return;
    NSString *key = sd.key;
    BOOL asc = sd.ascending;
    [_filteredEntries sortUsingComparator:^NSComparisonResult(BldBrowseEntry *a, BldBrowseEntry *b) {
        NSComparisonResult r = NSOrderedSame;
        if ([key isEqualToString:@"path"]) r = [a.path localizedStandardCompare:b.path];
        else if ([key isEqualToString:@"size"]) r = (a.size < b.size) ? NSOrderedAscending : (a.size > b.size ? NSOrderedDescending : NSOrderedSame);
        else if ([key isEqualToString:@"packed"]) r = (a.packedSize < b.packedSize) ? NSOrderedAscending : (a.packedSize > b.packedSize ? NSOrderedDescending : NSOrderedSame);
        else if ([key isEqualToString:@"ratio"]) r = (a.ratioVal < b.ratioVal) ? NSOrderedAscending : (a.ratioVal > b.ratioVal ? NSOrderedDescending : NSOrderedSame);
        else r = [a.flagsText compare:b.flagsText];
        return asc ? r : (NSComparisonResult)(-r);
    }];
    [tableView reloadData];
    _treemapView.entries = _filteredEntries;
}

/* ============================================================================
 * Drag-and-Drop, Pointer Stir & Finder Open Integration
 * ========================================================================== */

- (void)bldPointerMovedToPoint:(NSPoint)pt {
    CGFloat w = MAX(1.0, _rootView.bounds.size.width);
    CGFloat h = MAX(1.0, _rootView.bounds.size.height);
    _pointerUV = NSMakePoint(fmax(0.0, fmin(1.0, pt.x / w)), fmax(0.0, fmin(1.0, pt.y / h)));
    [self wakeAnimationForSeconds:0.6];
}

- (void)bldDragEnteredAtPoint:(NSPoint)pt {
    _shaderDragTarget = 1.0f;
    _dropZone.dragActive = YES;
    _dropZone.pointerPt = [_dropZone convertPoint:pt fromView:_rootView];
    [_dropZone setNeedsDisplay:YES];
    [self bldDragUpdatedAtPoint:pt];
}

- (void)bldDragUpdatedAtPoint:(NSPoint)pt {
    CGFloat w = MAX(1.0, _rootView.bounds.size.width);
    CGFloat h = MAX(1.0, _rootView.bounds.size.height);
    _pointerUV = NSMakePoint(fmax(0.0, fmin(1.0, pt.x / w)), fmax(0.0, fmin(1.0, pt.y / h)));
    _dropZone.pointerPt = [_dropZone convertPoint:pt fromView:_rootView];
    [self wakeAnimationForSeconds:0.8];
}

- (void)bldDragExited {
    _shaderDragTarget = 0.0f;
    _dropZone.dragActive = NO;
    [_dropZone setNeedsDisplay:YES];
    [self wakeAnimationForSeconds:0.6];
}

- (void)stagePaths:(NSArray<NSString *> *)paths {
    for (NSString *p in paths) {
        if (p.length == 0 || [_stagedPaths containsObject:p]) continue;
        [_stagedPaths addObject:p];
        _stagedTotalBytes += compute_path_bytes_and_items(p, _stagedBreakdown);
    }
    /* Sort breakdown largest-first, cap at 7 visible segments + "other" */
    [_stagedBreakdown sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        uint64_t va = [a[@"bytes"] unsignedLongLongValue];
        uint64_t vb = [b[@"bytes"] unsignedLongLongValue];
        return (va > vb) ? NSOrderedAscending : (va < vb ? NSOrderedDescending : NSOrderedSame);
    }];
    if (_stagedBreakdown.count > 7) {
        uint64_t otherBytes = 0;
        for (NSUInteger i = 6; i < _stagedBreakdown.count; i++) {
            otherBytes += [_stagedBreakdown[i][@"bytes"] unsignedLongLongValue];
        }
        NSMutableArray<NSDictionary *> *trimmed = [[_stagedBreakdown subarrayWithRange:NSMakeRange(0, 6)] mutableCopy];
        [trimmed addObject:@{ @"name": @"other items", @"bytes": @(otherBytes), @"incompressible": @NO }];
        _stagedBreakdown = trimmed;
    }

    if (_browseMode) [self setBrowseMode:NO animated:YES];
    [self updateControlsForFormatAndValidation];
    [self setStatusMessage:[NSString stringWithFormat:@"%lu item(s) staged · %@",
                            (unsigned long)_stagedPaths.count, format_bytes_str(_stagedTotalBytes)]
                  dotColor:COL_ACCENT_DOT glowing:NO];
    [self appendLogLevel:@"INFO" message:[NSString stringWithFormat:@"Staged %lu item(s), total %@",
                                          (unsigned long)_stagedPaths.count, format_bytes_str(_stagedTotalBytes)]];
    [self wakeAnimationForSeconds:0.8];
}

- (BOOL)bldHandleDroppedURLs:(NSArray<NSURL *> *)urls optionHeld:(BOOL)optionHeld {
    if (urls.count == 0) return NO;
    if (urls.count == 1 && !optionHeld) {
        NSString *p = urls.firstObject.path;
        BOOL isDir = NO;
        [[NSFileManager defaultManager] fileExistsAtPath:p isDirectory:&isDir];
        int32_t detected = isDir ? BLD_FMT_AUTO : detect_format_path(p);
        if (detected != BLD_FMT_AUTO) {
            [self openArchiveToBrowse:p password:nil];
            return YES;
        }
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSURL *u in urls) if (u.path.length > 0) [paths addObject:u.path];
    [self stagePaths:paths];
    return YES;
}

- (BOOL)shouldIgnoreAppKitOpenPath:(NSString *)path {
    if (!path || path.length == 0) return YES;
    NSString *std = path.stringByStandardizingPath;
    if (_config.screenshot_path && _config.screenshot_path[0] != '\0') {
        if ([std isEqualToString:[NSString stringWithUTF8String:_config.screenshot_path].stringByStandardizingPath]) return YES;
    }
    if (_config.shader_path && _config.shader_path[0] != '\0') {
        if ([std isEqualToString:[NSString stringWithUTF8String:_config.shader_path].stringByStandardizingPath]) return YES;
    }
    if (_config.stage_path && _config.stage_path[0] != '\0') {
        if ([std isEqualToString:[NSString stringWithUTF8String:_config.stage_path].stringByStandardizingPath]) return YES;
    }
    return NO;
}

- (void)application:(NSApplication *)sender openURLs:(NSArray<NSURL *> *)urls {
    (void)sender;
    NSMutableArray<NSURL *> *filtered = [NSMutableArray array];
    for (NSURL *u in urls) {
        if (![self shouldIgnoreAppKitOpenPath:u.path]) [filtered addObject:u];
    }
    if (filtered.count == 0) return;
    _initialOpenHandled = YES;
    [self bldHandleDroppedURLs:filtered optionHeld:NO];
    [_window makeKeyAndOrderFront:nil];
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename {
    (void)sender;
    if ([self shouldIgnoreAppKitOpenPath:filename]) return NO;
    _initialOpenHandled = YES;
    BOOL ok = [self bldHandleDroppedURLs:@[[NSURL fileURLWithPath:filename]] optionHeld:NO];
    [_window makeKeyAndOrderFront:nil];
    return ok;
}

/* ============================================================================
 * Smoke Screenshot Capture (Live Metal offscreen + Crisp CoreGraphics AppKit)
 * ========================================================================== */

- (BOOL)writeSmokeScreenshotToPath:(NSString *)outPath {
    if (!outPath || outPath.length == 0) return NO;
    [self syncUniformsAndRender];
    [_rootView layoutSubtreeIfNeeded];

    CGFloat scale = _window.backingScaleFactor ?: 2.0;
    NSRect bounds = _rootView.bounds;
    NSUInteger pw = (NSUInteger)MAX(1.0, round(bounds.size.width * scale));
    NSUInteger ph = (NSUInteger)MAX(1.0, round(bounds.size.height * scale));

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef cg = CGBitmapContextCreate(NULL, pw, ph, 8, pw * 4, cs,
                                            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    if (!cg) { CGColorSpaceRelease(cs); return NO; }

    CGContextSetRGBFillColor(cg, 9.0/255.0, 7.0/255.0, 8.0/255.0, 1.0);
    CGContextFillRect(cg, CGRectMake(0, 0, pw, ph));

    CGImageRef bgImg = [_backdropView snapshotCGImageAtScale:scale];
    if (bgImg) {
        CGContextDrawImage(cg, CGRectMake(0, 0, pw, ph), bgImg);
        CGImageRelease(bgImg);
    }

    NSBitmapImageRep *appRep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)pw
                      pixelsHigh:(NSInteger)ph
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    appRep.size = bounds.size;
    [_rootView cacheDisplayInRect:bounds toBitmapImageRep:appRep];
    if (appRep.CGImage) {
        CGContextDrawImage(cg, CGRectMake(0, 0, pw, ph), appRep.CGImage);
    }

    /* Composite live GPU Leech blood-tank treemap when Map mode is visible */
    if (_browseMode && _mapMode && !_treemapView.hidden) {
        CGImageRef tmImg = [_treemapView snapshotCGImageAtScale:scale];
        if (tmImg) {
            NSRect tf = [_treemapView convertRect:_treemapView.bounds toView:_rootView];
            CGFloat ty = bounds.size.height - tf.origin.y - tf.size.height;
            CGContextSaveGState(cg);
            CGRect clipRect = CGRectMake(tf.origin.x * scale, ty * scale,
                                         tf.size.width * scale, tf.size.height * scale);
            CGPathRef rpath = CGPathCreateWithRoundedRect(clipRect, 12.0 * scale, 12.0 * scale, NULL);
            CGContextAddPath(cg, rpath);
            CGContextClip(cg);
            CGPathRelease(rpath);
            CGContextDrawImage(cg, clipRect, tmImg);
            CGImageRelease(tmImg);
            CGContextRestoreGState(cg);
            /* Re-draw crisp Retina label overlay + detail card directly above the blood tanks */
            NSBitmapImageRep *ovRep = [[NSBitmapImageRep alloc]
                initWithBitmapDataPlanes:NULL
                              pixelsWide:(NSInteger)MAX(1.0, round(tf.size.width * scale))
                              pixelsHigh:(NSInteger)MAX(1.0, round(tf.size.height * scale))
                           bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                          colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            ovRep.size = tf.size;
            [_treemapView.labelOverlay cacheDisplayInRect:_treemapView.labelOverlay.bounds toBitmapImageRep:ovRep];
            if (ovRep.CGImage) {
                CGContextDrawImage(cg, CGRectMake(tf.origin.x * scale, ty * scale,
                                                  tf.size.width * scale, tf.size.height * scale), ovRep.CGImage);
            }
            if (!_tileDetailCard.hidden) {
                NSRect df = [_tileDetailCard convertRect:_tileDetailCard.bounds toView:_rootView];
                NSBitmapImageRep *dcRep = [[NSBitmapImageRep alloc]
                    initWithBitmapDataPlanes:NULL
                                  pixelsWide:(NSInteger)MAX(1.0, round(df.size.width * scale))
                                  pixelsHigh:(NSInteger)MAX(1.0, round(df.size.height * scale))
                               bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                              colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                dcRep.size = df.size;
                [_tileDetailCard cacheDisplayInRect:_tileDetailCard.bounds toBitmapImageRep:dcRep];
                if (dcRep.CGImage) {
                    CGFloat dy = bounds.size.height - df.origin.y - df.size.height;
                    CGContextDrawImage(cg, CGRectMake(df.origin.x * scale, dy * scale,
                                                      df.size.width * scale, df.size.height * scale), dcRep.CGImage);
                }
            }
        }
    }

    if (!_progressView.hidden) {
        CGImageRef pImg = [_progressView snapshotCGImageAtScale:scale];
        if (pImg) {
            NSRect pf = [_progressView convertRect:_progressView.bounds toView:_rootView];
            CGFloat py = bounds.size.height - pf.origin.y - pf.size.height;
            CGContextDrawImage(cg, CGRectMake(pf.origin.x * scale, py * scale,
                                              pf.size.width * scale, pf.size.height * scale), pImg);
            CGImageRelease(pImg);
        }
    }

    CGImageRef finalImg = CGBitmapContextCreateImage(cg);
    CGContextRelease(cg);
    CGColorSpaceRelease(cs);
    if (!finalImg) return NO;

    NSURL *outURL = [NSURL fileURLWithPath:outPath];
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)outURL,
                                                                 (__bridge CFStringRef)UTTypePNG.identifier,
                                                                 1, NULL);
    BOOL ok = NO;
    if (dest) {
        CGImageDestinationAddImage(dest, finalImg, NULL);
        ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
    }
    CGImageRelease(finalImg);
    return ok;
}

/* ============================================================================
 * NSApplicationDelegate & NSWindowDelegate
 * ========================================================================== */

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    [self relayoutViews];
    [self syncUniformsAndRender];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self buildMainMenu];
    [self buildUI];

    NSArray<NSString *> *launchArgs = [NSProcessInfo processInfo].arguments;
    BOOL flagCelebrate = [launchArgs containsObject:@"--celebrate"];
    BOOL hasScreenshot = (_config.screenshot_path && _config.screenshot_path[0] != '\0');
    _previewHoverTileIdx = -1;
    _previewSelectTileIdx = -1;
    for (NSUInteger i = 0; i + 1 < launchArgs.count; i++) {
        if ([launchArgs[i] isEqualToString:@"--hover-tile"]) {
            _previewHoverTileIdx = launchArgs[i + 1].integerValue;
        } else if ([launchArgs[i] isEqualToString:@"--select-tile"]) {
            _previewSelectTileIdx = launchArgs[i + 1].integerValue;
        }
    }

    if (flagCelebrate) {
        _config.initial_mode = BLD_GUI_MODE_COMPRESS;
        _config.initial_log_open = 0;
        _fluidPhase = BLD_FLUID_CELEBRATE;
        _fluidPhaseElapsed = 0.0;
        _fluidLevel = 1.0f;
        _fluidGoal = 1.0f;
        _uiChromeAlpha = 0.0f;
        _celebrateAlpha = 1.0f;
        _celebrateScale = 1.0f;
        _celebratePreviewLocked = hasScreenshot;
        _shaderMode = 5u;
        _shaderProgressGoal = 1.0f;
        _shaderProgressLevel = 1.0f;
        _celebrationView.sizeText = @"132 MB";
        _celebrationView.timeText = @"24.3 s";
        _celebrationView.detailText = @"390 MB → 132 MB · 66.2% saved";
    } else if (_config.preview_progress_milli >= 0) {
        float frac = fmaxf(0.0f, fminf(1.0f, (float)_config.preview_progress_milli / 1000.0f));
        _previewProgressActive = YES;
        _shaderProgressGoal = frac;
        _shaderProgressLevel = frac;
        _shaderVelocity = 0.65f;
        if (_config.initial_mode != BLD_GUI_MODE_BROWSE && !_config.initial_map_mode) {
            /* Full-window rising blood-fluid preview behind Compress UI! */
            _fluidPhase = BLD_FLUID_RISING;
            _fluidGoal = frac;
            _fluidLevel = frac;
            _fluidVel = 0.0f;
            _shaderMode = 4u;
        } else {
            _shaderMode = 1u;
        }
        [self setStatusMessage:[NSString stringWithFormat:@"%.0f%% · Compressing archive…", frac * 100.0]
                      dotColor:COL_ACCENT_DOT glowing:YES];
    }

    if (_config.initial_log_open) {
        [self setLogDrawerOpen:YES animated:NO];
    }
    if (_config.initial_map_mode) {
        _mapMode = YES;
        [_listMapSwitcher setSelectedIndex:1 animated:NO];
        [self setBrowseMode:YES animated:NO];
    } else if (_config.initial_mode == BLD_GUI_MODE_BROWSE) {
        [self setBrowseMode:YES animated:NO];
    } else if (_config.preview_progress_milli >= 0 && _fluidPhase == BLD_FLUID_IDLE) {
        CGFloat targetH = [self baseWindowHeightForBrowse:NO];
        [_window setFrame:NSMakeRect(_window.frame.origin.x, _window.frame.origin.y, kCompressW, targetH) display:YES];
    }

    [_window center];
    [_window makeFirstResponder:flagCelebrate ? _celebrationView : nil];
    [_window makeKeyAndOrderFront:nil];
    if (!hasScreenshot) {
        [NSApp activate];
    }

    if (_config.stage_path && _config.stage_path[0] != '\0') {
        NSString *sp = [NSString stringWithUTF8String:_config.stage_path];
        [self stagePaths:@[sp]];
        _dropZone.shownBytes = (double)_stagedTotalBytes;
        [_dropZone setNeedsDisplay:YES];
        if (flagCelebrate && _stagedTotalBytes > 0) {
            uint64_t compBytes = (uint64_t)((double)_stagedTotalBytes * 0.34);
            _celebrationView.sizeText = format_bytes_str(compBytes);
            _celebrationView.timeText = @"24.3 s";
            _celebrationView.detailText = [NSString stringWithFormat:@"%@ → %@ · 66.0%% saved",
                                           format_bytes_str(_stagedTotalBytes), format_bytes_str(compBytes)];
            [_celebrationView setNeedsDisplay:YES];
        }
    } else if (_config.open_path && _config.open_path[0] != '\0' && !_initialOpenHandled) {
        NSString *op = [NSString stringWithUTF8String:_config.open_path];
        [self bldHandleDroppedURLs:@[[NSURL fileURLWithPath:op]] optionHeld:(_config.initial_mode == BLD_GUI_MODE_COMPRESS)];
    }

    if (!flagCelebrate && _config.preview_progress_milli >= 0 && _config.stage_path && _config.stage_path[0] != '\0') {
        float frac = fmaxf(0.0f, fminf(1.0f, (float)_config.preview_progress_milli / 1000.0f));
        uint64_t doneBytes = (uint64_t)((double)_stagedTotalBytes * frac);
        [self setStatusMessage:[NSString stringWithFormat:@"%.0f%% · %@ / %@",
                                frac * 100.0, format_bytes_str(doneBytes), format_bytes_str(_stagedTotalBytes)]
                      dotColor:COL_ACCENT_DOT glowing:YES];
    }

    [self relayoutViews];
    [self applyUiChromeVisibility];
    [self wakeAnimationForSeconds:0.8];
    [self syncUniformsAndRender];

    if (_config.screenshot_path && _config.screenshot_path[0] != '\0') {
        int32_t delayMs = (_config.smoke_delay_ms > 50) ? _config.smoke_delay_ms : 650;
        NSString *shotPath = [NSString stringWithUTF8String:_config.screenshot_path];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delayMs * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            BOOL ok = [self writeSmokeScreenshotToPath:shotPath];
            fprintf(stderr, "[bld-gui] smoke screenshot %s -> %s\n",
                    ok ? "OK" : "FAILED", shotPath.UTF8String);
            if (self.config.smoke_quit) {
                [NSApp terminate:nil];
            }
        });
    }
}

@end

/* ============================================================================
 * Public C ABI Entry Points (native/shim_gui.h)
 * ========================================================================== */

uint32_t bld_gui_abi_version(void) {
    return BLD_GUI_ABI_VERSION;
}

uint32_t bld_gui_probe_tool_mask(void) {
    bld_tool_info tools[BLD_TOOL_COUNT];
    int32_t n = bld_tool_probe_all(tools, BLD_TOOL_COUNT);
    uint32_t mask = 0;
    for (int32_t i = 0; i < n && i < BLD_TOOL_COUNT; i++) {
        if (tools[i].found) mask |= (1u << (uint32_t)tools[i].tool_id);
    }
    return mask;
}

int32_t bld_gui_run(const bld_gui_config *cfg) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        BldAppController *ctrl = [[BldAppController alloc] initWithConfig:cfg];
        app.delegate = ctrl;
        [app run];
    }
    return 0;
}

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
) {
    bld_gui_config cfg = {
        .open_path = (open_path && open_path[0] != '\0') ? open_path : NULL,
        .stage_path = (stage_path && stage_path[0] != '\0') ? stage_path : NULL,
        .screenshot_path = (screenshot_path && screenshot_path[0] != '\0') ? screenshot_path : NULL,
        .shader_path = (shader_path && shader_path[0] != '\0') ? shader_path : NULL,
        .initial_mode = initial_mode,
        .initial_log_open = initial_log_open,
        .initial_map_mode = initial_map_mode,
        .preview_progress_milli = preview_progress_milli,
        .smoke_delay_ms = smoke_delay_ms,
        .smoke_quit = smoke_quit,
        .tool_mask = 0
    };
    return bld_gui_run(&cfg);
}

int32_t bld_gui_launch(
    const char *open_path,
    const char *screenshot_path,
    const char *shader_path,
    int32_t     initial_mode,
    int32_t     initial_log_open,
    int32_t     smoke_delay_ms,
    int32_t     smoke_quit
) {
    return bld_gui_launch_ex(open_path, NULL, screenshot_path, shader_path,
                             initial_mode, initial_log_open, 0, -1, smoke_delay_ms, smoke_quit);
}
