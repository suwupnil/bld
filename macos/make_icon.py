#!/usr/bin/env python3
"""
Procedural macOS AppIcon.icns generator for `bld`.

Zero third-party dependencies: uses only Python stdlib (math, struct, zlib,
subprocess, tempfile, pathlib) plus macOS built-in `iconutil`.

Design (original, zero copied assets):
  Warm obsidian macOS squircle with subtle crimson ember glow, containing a
  crisp stacked-archive geometric emblem — three rounded precision slabs rising
  from deep charcoal-burgundy to bright blood-red, pinned by a minimal vertical
  compression clasp bar with subtle bone-white ticks.

Palette matches docs/design-spec.md Section 3:
  #0b0809 bg.canvas     #1a1416 bg.surface     #382c2e border.subtle
  #4a0410 accent.deep   #ad0d1f liquid.rich    #d8152d accent.primary
  #ef2430 liquid.fresh  #ff806c meniscus       #f4eae4 text.primary
"""

from __future__ import annotations

import math
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

# ---------------------------------------------------------------------------
# Color helpers (sRGB 0..255 <-> 0..1 floats)
# ---------------------------------------------------------------------------
def hex_rgb(value: str) -> tuple[float, float, float]:
    value = value.lstrip("#")
    return (
        int(value[0:2], 16) / 255.0,
        int(value[2:4], 16) / 255.0,
        int(value[4:6], 16) / 255.0,
    )


C_CANVAS_TOP = hex_rgb("#1c1316")
C_CANVAS_BOT = hex_rgb("#0b0809")
C_EMBER      = hex_rgb("#5a0616")
C_RIM_TOP    = hex_rgb("#684d52")
C_RIM_BOT    = hex_rgb("#261a1d")

C_SLAB3_TOP  = hex_rgb("#4a1f28")  # bottom (widest) slab
C_SLAB3_BOT  = hex_rgb("#241015")
C_SLAB3_EDGE = hex_rgb("#7d3340")

C_SLAB2_TOP  = hex_rgb("#a80f23")  # middle slab
C_SLAB2_BOT  = hex_rgb("#5d0613")
C_SLAB2_EDGE = hex_rgb("#dc384a")

C_SLAB1_TOP  = hex_rgb("#f02733")  # top focal slab
C_SLAB1_BOT  = hex_rgb("#b00f26")
C_SLAB1_EDGE = hex_rgb("#ff8a78")

C_CLASP_DARK = hex_rgb("#12090b")
C_CLASP_MID  = hex_rgb("#241317")
C_CLASP_BONE = hex_rgb("#f4eae4")


def clamp01(x: float) -> float:
    return 0.0 if x <= 0.0 else (1.0 if x >= 1.0 else x)


def smoothstep(e0: float, e1: float, x: float) -> float:
    t = clamp01((x - e0) / (e1 - e0))
    return t * t * (3.0 - 2.0 * t)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp3(
    a: tuple[float, float, float], b: tuple[float, float, float], t: float
) -> tuple[float, float, float]:
    return (
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    )


def over(
    dst_r: float,
    dst_g: float,
    dst_b: float,
    dst_a: float,
    src_r: float,
    src_g: float,
    src_b: float,
    src_a: float,
) -> tuple[float, float, float, float]:
    """Straight-alpha Porter-Duff source-over."""
    if src_a <= 0.0:
        return dst_r, dst_g, dst_b, dst_a
    if src_a >= 1.0:
        return src_r, src_g, src_b, 1.0
    out_a = src_a + dst_a * (1.0 - src_a)
    if out_a <= 1e-6:
        return 0.0, 0.0, 0.0, 0.0
    inv = 1.0 / out_a
    return (
        (src_r * src_a + dst_r * dst_a * (1.0 - src_a)) * inv,
        (src_g * src_a + dst_g * dst_a * (1.0 - src_a)) * inv,
        (src_b * src_a + dst_b * dst_a * (1.0 - src_a)) * inv,
        out_a,
    )


def sd_rrect(x: float, y: float, cx: float, cy: float, hw: float, hh: float, r: float) -> float:
    dx = abs(x - cx) - (hw - r)
    dy = abs(y - cy) - (hh - r)
    ox = dx if dx > 0.0 else 0.0
    oy = dy if dy > 0.0 else 0.0
    m = dx if dx > dy else dy
    return math.hypot(ox, oy) + (m if m < 0.0 else 0.0) - r


def sd_squircle(x: float, y: float, cx: float, cy: float, half: float, power: float = 4.6) -> float:
    """Smooth continuous-corner macOS-style superellipse SDF (approx distance in px)."""
    ax = abs(x - cx) / half
    ay = abs(y - cy) / half
    p = (ax ** power + ay ** power) ** (1.0 / power)
    return (p - 1.0) * half


def render_icon(size: int) -> bytes:
    """Render an RGBA icon directly at `size` px with analytical AA and PNG encode."""
    inv_s = 1.0 / size
    # Scale factors normalized to 1024 px design grid
    k = size / 1024.0
    aa = 1.0  # 1 px analytical feather (tight, razor-sharp edges at every size)
    cx = size * 0.5
    cy = size * 0.5

    # macOS icon safe zone (~824 / 1024 squircle centered)
    sq_half = 412.0 * k
    sq_shadow_cy = cy + 16.0 * k
    sq_shadow_blur = max(1.5, 34.0 * k)

    # Stacked-archive geometric emblem (3 crisp layered slabs + vertical clasp)
    # Normalized positions tuned so silhouettes stay unmistakable even at 16x16.
    slabs = [
        # (cy_off, half_w, half_h, radius, c_top, c_bot, c_edge, shadow_off, shadow_blur, shadow_alpha)
        (146.0 * k, 258.0 * k, 74.0 * k, 32.0 * k, C_SLAB3_TOP, C_SLAB3_BOT, C_SLAB3_EDGE, 20.0 * k, 24.0 * k, 0.55),
        (  8.0 * k, 232.0 * k, 78.0 * k, 32.0 * k, C_SLAB2_TOP, C_SLAB2_BOT, C_SLAB2_EDGE, 22.0 * k, 22.0 * k, 0.50),
        (-136.0 * k, 204.0 * k, 82.0 * k, 34.0 * k, C_SLAB1_TOP, C_SLAB1_BOT, C_SLAB1_EDGE, 24.0 * k, 24.0 * k, 0.45),
    ]

    # Central vertical compression clasp pinning the stacked slabs (symmetrical top/bottom overhang)
    clasp_hw = 54.0 * k
    clasp_cy = cy + 1.0 * k
    clasp_hh = 222.0 * k
    clasp_r = 18.0 * k

    # Bone-white precision ticks inside clasp (readability at 16–1024 px)
    tick_hw = 28.0 * k
    tick_hh = max(0.8, 12.0 * k)
    tick_r = min(tick_hh, 6.0 * k)
    tick_ys = (cy - 136.0 * k, cy + 8.0 * k, cy + 146.0 * k)
    show_ticks = size >= 16

    # Minimalist crimson/obsidian top inner highlight thickness
    rim_w = max(0.9, 3.0 * k)
    slab_rim_w = max(0.75, 2.2 * k)

    raw = bytearray()
    prev_row = bytearray(size * 4)
    for iy in range(size):
        y = iy + 0.5
        ny = y * inv_s
        row = bytearray(size * 4)
        for ix in range(size):
            x = ix + 0.5
            nx = x * inv_s

            # 1. Outer ambient drop shadow beneath squircle
            sd_sh = sd_squircle(x, y, cx, sq_shadow_cy, sq_half + 4.0 * k)
            if sd_sh <= 0.0:
                sh_a = 0.28
            else:
                sh_a = 0.28 * math.exp(-sd_sh / sq_shadow_blur)
            r = g = b = 0.0
            a = sh_a

            # 2. Obsidian squircle body
            sd_sq = sd_squircle(x, y, cx, cy, sq_half)
            sq_mask = smoothstep(aa * 0.65, -aa * 0.65, sd_sq)
            if sq_mask > 0.001:
                # Base warm vertical gradient
                gt = clamp01((ny - 0.08) / 0.84)
                br, bg, bb = lerp3(C_CANVAS_TOP, C_CANVAS_BOT, gt)

                # Soft crimson ambient ember lift radiating from lower-center
                ex = (nx - 0.5) * 1.15
                ey = (ny - 0.62) * 1.25
                ember = math.exp(-(ex * ex + ey * ey) / 0.22)
                br += C_EMBER[0] * ember * 0.62
                bg += C_EMBER[1] * ember * 0.62
                bb += C_EMBER[2] * ember * 0.62

                # Faint secondary top crimson aura behind focal slab
                tx = (nx - 0.5) * 1.35
                ty = (ny - 0.30) * 1.65
                aura = math.exp(-(tx * tx + ty * ty) / 0.20)
                br += C_SLAB2_TOP[0] * aura * 0.16
                bg += C_SLAB2_TOP[1] * aura * 0.16
                bb += C_SLAB2_TOP[2] * aura * 0.16

                # Inner bevel rim around squircle (brighter along top edge)
                if sd_sq > -(rim_w * 2.4 + 2.0):
                    rim = 1.0 - smoothstep(0.0, rim_w, abs(sd_sq + rim_w * 0.6))
                    top_bias = clamp01(1.0 - (ny - 0.10) * 1.15)
                    rc, gc, bc = lerp3(C_RIM_BOT, C_RIM_TOP, top_bias)
                    rt = rim * lerp(0.55, 0.90, top_bias)
                    br = lerp(br, rc, rt)
                    bg = lerp(bg, gc, rt)
                    bb = lerp(bb, bc, rt)

                # Composite stacked slabs (bottom -> top)
                for (cy_off, hw, hh, rad, c_top, c_bot, c_edge, sh_off, sh_blur, sh_alpha) in slabs:
                    scy = cy + cy_off
                    # Quick vertical cull per slab
                    if abs(y - scy) > hh + sh_off + sh_blur * 2.2:
                        continue

                    # Soft directional slab shadow onto layer below
                    sd_lsh = sd_rrect(x, y, cx, scy + sh_off, hw - 4.0 * k, hh, rad)
                    lsh = sh_alpha * (1.0 if sd_lsh <= 0.0 else math.exp(-sd_lsh / max(1.0, sh_blur)))
                    if lsh > 0.002:
                        br *= (1.0 - lsh * 0.68)
                        bg *= (1.0 - lsh * 0.68)
                        bb *= (1.0 - lsh * 0.68)

                    sd_l = sd_rrect(x, y, cx, scy, hw, hh, rad)
                    lm = smoothstep(aa * 0.65, -aa * 0.65, sd_l)
                    if lm > 0.001:
                        lt = clamp01((y - (scy - hh)) / (2.0 * hh))
                        sr, sg, sb = lerp3(c_top, c_bot, lt)

                        # Subtle horizontal center specular boost
                        hx = abs(nx - 0.5) * 2.2
                        spec = math.exp(-hx * hx * 1.8) * (1.0 - lt) * 0.16
                        sr = clamp01(sr + spec)
                        sg = clamp01(sg + spec * 0.55)
                        sb = clamp01(sb + spec * 0.50)

                        # Crisp top-edge highlight lip
                        top_lip = smoothstep(0.0, slab_rim_w * 1.4, sd_l + slab_rim_w * 2.1) * (1.0 - lt)
                        edge_line = (1.0 - smoothstep(0.0, slab_rim_w, abs(sd_l + slab_rim_w * 0.55))) * lerp(0.28, 0.92, clamp01(1.0 - lt * 1.35))
                        et = clamp01(edge_line + top_lip * 0.18)
                        sr = lerp(sr, c_edge[0], et)
                        sg = lerp(sg, c_edge[1], et)
                        sb = lerp(sb, c_edge[2], et)

                        br = lerp(br, sr, lm)
                        bg = lerp(bg, sg, lm)
                        bb = lerp(bb, sb, lm)

                # Central compression clasp bar (obsidian steel frame)
                if abs(x - cx) < clasp_hw + 22.0 * k and abs(y - clasp_cy) < clasp_hh + 28.0 * k:
                    sd_csh = sd_rrect(x, y, cx, clasp_cy + 10.0 * k, clasp_hw + 2.0 * k, clasp_hh, clasp_r)
                    csh = 0.42 * (1.0 if sd_csh <= 0.0 else math.exp(-sd_csh / max(1.0, 12.0 * k)))
                    br *= (1.0 - csh)
                    bg *= (1.0 - csh)
                    bb *= (1.0 - csh)

                    sd_c = sd_rrect(x, y, cx, clasp_cy, clasp_hw, clasp_hh, clasp_r)
                    cm = smoothstep(aa * 0.65, -aa * 0.65, sd_c)
                    if cm > 0.001:
                        ct = clamp01((y - (clasp_cy - clasp_hh)) / (2.0 * clasp_hh))
                        cr, cg, cb = lerp3(C_CLASP_MID, C_CLASP_DARK, ct)
                        # Crisp hairline rim on clasp
                        crim = 1.0 - smoothstep(0.0, max(0.7, 2.0 * k), abs(sd_c + max(0.5, 1.0 * k)))
                        cr = lerp(cr, C_RIM_TOP[0], crim * 0.60)
                        cg = lerp(cg, C_RIM_TOP[1], crim * 0.50)
                        cb = lerp(cb, C_RIM_TOP[2], crim * 0.50)

                        # Three minimal bone-white horizontal lock ticks
                        if show_ticks:
                            for ty_pos in tick_ys:
                                sd_t = sd_rrect(x, y, cx, ty_pos, tick_hw, tick_hh, tick_r)
                                tm = smoothstep(aa * 0.6, -aa * 0.6, sd_t)
                                if tm > 0.001:
                                    cr = lerp(cr, C_CLASP_BONE[0], tm * 0.96)
                                    cg = lerp(cg, C_CLASP_BONE[1], tm * 0.96)
                                    cb = lerp(cb, C_CLASP_BONE[2], tm * 0.96)

                        br = lerp(br, cr, cm)
                        bg = lerp(bg, cg, cm)
                        bb = lerp(bb, cb, cm)

                # Subtle smooth gradient output (skip high-frequency dither so PNG compresses cleanly)
                r, g, b, a = over(r, g, b, a, br, bg, bb, sq_mask)

            # Premultiply-safe straight RGBA output bytes
            idx = ix * 4
            if a <= 1e-5:
                row[idx] = row[idx + 1] = row[idx + 2] = row[idx + 3] = 0
            else:
                row[idx] = int(round(clamp01(r) * 255.0))
                row[idx + 1] = int(round(clamp01(g) * 255.0))
                row[idx + 2] = int(round(clamp01(b) * 255.0))
                row[idx + 3] = int(round(clamp01(a) * 255.0))

        # PNG filter type 4 (Paeth) dramatically improves compression on 2D smooth gradients
        raw.append(4)
        stride = size * 4
        for j in range(stride):
            a_val = row[j - 4] if j >= 4 else 0
            b_val = prev_row[j]
            c_val = prev_row[j - 4] if j >= 4 else 0
            p = a_val + b_val - c_val
            pa = abs(p - a_val)
            pb = abs(p - b_val)
            pc = abs(p - c_val)
            if pa <= pb and pa <= pc:
                pred = a_val
            elif pb <= pc:
                pred = b_val
            else:
                pred = c_val
            raw.append((row[j] - pred) & 0xFF)
        prev_row = row

    return encode_png(size, size, bytes(raw))


def pack_icns(png_by_type: list[tuple[bytes, bytes]]) -> bytes:
    """Pack PNG payloads directly into an Apple .icns container (zero inflation)."""
    body = bytearray()
    for ostype, payload in png_by_type:
        body += ostype + struct.pack(">I", 8 + len(payload)) + payload
    return b"icns" + struct.pack(">I", 8 + len(body)) + bytes(body)


def png_chunk(tag: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(tag + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)


def encode_png(width: int, height: int, filtered_rgba: bytes) -> bytes:
    sig = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)  # 8-bit RGBA
    idat = zlib.compress(filtered_rgba, level=9)
    return sig + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")


def main() -> int:
    out_path = Path(__file__).resolve().parent / "AppIcon.icns"
    if len(sys.argv) > 1:
        out_path = Path(sys.argv[1]).resolve()

    # Standard macOS PNG-backed ICNS OSTypes covering 16..512 @1x and @2x.
    # Modern macOS (10.7+ through 27+) natively decodes all PNG OSTypes below.
    entries = [
        (b"icp4", 16),    # 16x16 @1x
        (b"ic11", 32),    # 16x16 @2x
        (b"icp5", 32),    # 32x32 @1x
        (b"ic12", 64),    # 32x32 @2x
        (b"icp6", 64),    # 64x64 @1x
        (b"ic07", 128),   # 128x128 @1x
        (b"ic13", 256),   # 128x128 @2x
        (b"ic08", 256),   # 256x256 @1x
        (b"ic14", 512),   # 256x256 @2x
        (b"ic09", 512),   # 512x512 @1x
        (b"ic10", 1024),  # 512x512 @2x
    ]

    cache: dict[int, bytes] = {}
    chunks: list[tuple[bytes, bytes]] = []
    for ostype, px in entries:
        if px not in cache:
            cache[px] = render_icon(px)
        chunks.append((ostype, cache[px]))
        print(f"  {ostype.decode('ascii')}  {px:4d}px  {len(cache[px]):7d} B")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    icns_bytes = pack_icns(chunks)
    out_path.write_bytes(icns_bytes)

    # Optionally validate with macOS iconutil if present
    if shutil.which("iconutil"):
        with tempfile.TemporaryDirectory(prefix="bld-icns-check-") as tmp:
            verify_dir = Path(tmp) / "verify.iconset"
            subprocess.run(
                ["iconutil", "-c", "iconset", str(out_path), "-o", str(verify_dir)],
                check=True,
            )

    print(f"wrote {out_path} ({len(icns_bytes)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
