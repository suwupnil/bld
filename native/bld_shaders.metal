// bld_shaders.metal — Obsidian & crimson-glass shaders for bld (macOS 15+).
// Compiles offline (`xcrun -sdk macosx metal`) or at runtime via
// `newLibraryWithSource:options:error:` (MTLLanguageVersion3_0).
// Linear sRGB output (bind `BGRA8Unorm_sRGB` or define `BLD_OUTPUT_SRGB=1`).
// Entry points:
//   - bld_fullscreen_vertex, bld_backdrop_fragment, bld_progress_fragment
//     (Uniform binding: [[buffer(0)]] BldShaderUniforms, 48 bytes)
//   - bld_tile_blood_vertex, bld_tile_blood_fragment
//     (Instanced binding: [[buffer(0)]] constant BldTileInstance*, 80 bytes/instance,
//      drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:N)

#include <metal_stdlib>
using namespace metal;

struct BldShaderUniforms {
    float2 viewport_px;     // Offset  0: render target dimensions in pixels
    float2 pointer_uv;      // Offset  8: normalized cursor (0..1), origin top-left
    float  time;            // Offset 16: wrapped 0..8.0s clock (seamless periodic waves)
    float  progress;        // Offset 20: 0.0..1.0 (negative = indeterminate stream)
    float  velocity;        // Offset 24: 0.0..1.0 smoothed byte-throughput stir
    float  drag_amount;     // Offset 28: 0.0..1.0 eased magnetic drag-over intensity
    float  pulse_done;      // Offset 32: 1.0 -> 0.0 one-shot success decay (~0.9s)
    float  pulse_error;     // Offset 36: 1.0 -> 0.0 one-shot error decay (~1.1s)
    float  reduce_motion;   // Offset 40: 1.0 = Accessibility Reduce Motion active
    uint   mode;            // Offset 44: 0 = idle, 1 = active_bar, 2 = complete, 3 = error
};

struct BldVertexOut {
    float4 position [[position]];
    float2 uv;              // (0,0) top-left -> (1,1) bottom-right
};

// Timing constants (all motion uses integer multiples of kOmega for seamless 8.0s wrap)
constant float kTau         = 6.28318530718f;
constant float kLoopSeconds = 8.0f;
constant float kOmega       = kTau / kLoopSeconds;

// Design tokens in linear sRGB
constant float3 kBgObsidian     = float3(0.00273f, 0.00212f, 0.00243f); // #090708
constant float3 kBgPanel        = float3(0.00560f, 0.00380f, 0.00450f); // #110c0e
constant float3 kBgSurface      = float3(0.01030f, 0.00700f, 0.00800f); // #1a1416
constant float3 kBorderSubtle   = float3(0.03950f, 0.02520f, 0.02730f); // #382c2e
constant float3 kBoneSpecular   = float3(0.90470f, 0.82280f, 0.77580f); // #f4eae4

constant float3 kSpotCrimson    = float3(0.20500f, 0.00300f, 0.01030f); // #7d0a1a
constant float3 kAccentPrimary  = float3(0.68670f, 0.00750f, 0.02620f); // #d8152d
constant float3 kAccentDeep     = float3(0.06850f, 0.00120f, 0.00520f); // #4a0410
constant float3 kLobeWarm       = float3(0.02200f, 0.00190f, 0.00380f); // #29070d
constant float3 kReducedCorner  = float3(0.01450f, 0.00180f, 0.00340f); // #20060c

constant float3 kLiquidFresh    = float3(0.86000f, 0.01800f, 0.03000f); // #ef2430
constant float3 kLiquidRich     = float3(0.42000f, 0.00400f, 0.01400f); // #ad0d1f
constant float3 kLiquidDeep     = float3(0.03600f, 0.00070f, 0.00330f); // #36020b
constant float3 kDoneDeep       = float3(0.02100f, 0.00110f, 0.00290f); // #26040a
constant float3 kDoneRich       = float3(0.11500f, 0.00300f, 0.00850f); // #5e0b18
constant float3 kDoneCrest      = float3(0.23500f, 0.00680f, 0.01700f); // #861221
constant float3 kRoseCream      = float3(1.00000f, 0.29610f, 0.22320f); // #ff9482
constant float3 kHalo           = float3(0.40000f, 0.01000f, 0.01800f); // #aa1924

// Full-window blood-fluid tokens (modes 4 & 5, linear sRGB)
constant float3 kFluidDeep      = float3(0.01300f, 0.00091f, 0.00243f); // #1e0308
constant float3 kFluidMid       = float3(0.15590f, 0.00368f, 0.01033f); // #6e0c1a
constant float3 kFluidRich      = float3(0.47930f, 0.00699f, 0.02315f); // #b8142a
constant float3 kFluidCrest     = float3(0.80700f, 0.01764f, 0.04519f); // #e8243c
constant float3 kFluidLip       = float3(1.00000f, 0.34190f, 0.27050f); // #ff9e8e

// Leech marbled blood tank tokens (linear sRGB)
constant float3 kHeadspace      = float3(0.00478f, 0.00152f, 0.00212f); // #0f0507
constant float3 kBloodClot      = float3(0.03310f, 0.00091f, 0.00243f); // #330308
constant float3 kBloodCurrent   = float3(0.47930f, 0.00605f, 0.01764f); // #b81224
constant float3 kBloodVein      = float3(0.85499f, 0.02416f, 0.04519f); // #ee2b3c
constant float3 kCrestScarlet   = float3(1.00000f, 0.10220f, 0.08440f); // #ff5a52
constant float3 kCrestHighlight = float3(1.00000f, 0.32780f, 0.27050f); // #ff9b8e
constant float3 kWhiteRim       = float3(0.94730f, 0.89620f, 0.86320f); // #f8f1ec
constant float3 kHazardAmber    = float3(0.95000f, 0.25500f, 0.06800f); // Zip-Slip rim accent

constant float3 kEmeraldSage    = float3(0.03430f, 0.57110f, 0.19810f); // #34c77b
constant float3 kEmeraldGlint   = float3(0.19000f, 0.72000f, 0.42000f); // soft sage-emerald sheen
constant float3 kErrorDeep      = float3(0.05200f, 0.00480f, 0.00460f); // #3f0e0e
constant float3 kErrorEmber     = float3(0.29500f, 0.02400f, 0.01150f); // #932b1c
constant float3 kErrorAmber     = float3(0.69400f, 0.14700f, 0.03950f); // #d96b38
constant float3 kErrorEdge      = float3(0.88000f, 0.12500f, 0.07200f); // muted ember-crimson

// ============================================================================
// Shared Math, Color & Seamless Periodic Noise Helpers
// ============================================================================

static inline float3 bld_linear_to_srgb(float3 c) {
    c = clamp(c, 0.0f, 1.0f);
    float3 lo = c * 12.92f;
    float3 hi = 1.055f * pow(max(c, float3(0.0f)), float3(1.0f / 2.4f)) - 0.055f;
    return select(hi, lo, c <= float3(0.0031308f));
}

static inline float3 bld_srgb_to_linear(float3 c) {
    c = clamp(c, 0.0f, 1.0f);
    float3 lo = c * (1.0f / 12.92f);
    float3 hi = pow(max((c + 0.055f) * (1.0f / 1.055f), float3(0.0f)), float3(2.4f));
    return select(hi, lo, c <= float3(0.04045f));
}

static inline float bld_ign(float2 pixel_pos) {
    // Interleaved gradient noise in [0, 1)
    return fract(52.9829189f * fract(dot(pixel_pos, float2(0.06711056f, 0.00583715f))));
}

static inline float3 bld_finalize_rgb(float3 linear_rgb, float2 pixel_pos) {
    // Apply +/-0.5 LSB dither in sRGB-encoded space so dark obsidian (#090708)
    // stays free of both 8-bit contour banding and oversized linear speckle.
    float dither = (bld_ign(pixel_pos) - 0.5f) * (1.0f / 255.0f);
    float3 srgb = clamp(bld_linear_to_srgb(linear_rgb) + dither, 0.0f, 1.0f);
#ifdef BLD_OUTPUT_SRGB
    return srgb;
#else
    return bld_srgb_to_linear(srgb);
#endif
}

static inline float bld_sd_rounded_box(float2 p, float2 half_extents, float radius) {
    float r = min(radius, min(half_extents.x, half_extents.y));
    float2 q = abs(p) - (half_extents - float2(r));
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
}

static inline float2 bld_hash22(float2 ip) {
    float2 q = fract(ip * float2(0.1031f, 0.1030f));
    q += dot(q, q.yx + 33.33f);
    return fract((q.xx + q.yx) * q.xy);
}

static inline float bld_grad_noise_periodic(float2 p, float phase) {
    float2 i = floor(p);
    float2 f = fract(p);
    // Quintic C2 interpolation prevents visible crease lines across dark gradients.
    float2 u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);

    float2 h00 = bld_hash22(i + float2(0.0f, 0.0f));
    float2 h10 = bld_hash22(i + float2(1.0f, 0.0f));
    float2 h01 = bld_hash22(i + float2(0.0f, 1.0f));
    float2 h11 = bld_hash22(i + float2(1.0f, 1.0f));

    // Counter-rotating unit gradients over exact integer multiples of kTau -> 8.0s seamless.
    float a00 = h00.x * kTau + phase * (h00.y > 0.5f ? 1.0f : -1.0f);
    float a10 = h10.x * kTau + phase * (h10.y > 0.5f ? 1.0f : -1.0f);
    float a01 = h01.x * kTau + phase * (h01.y > 0.5f ? 1.0f : -1.0f);
    float a11 = h11.x * kTau + phase * (h11.y > 0.5f ? 1.0f : -1.0f);

    float g00 = dot(float2(cos(a00), sin(a00)), f - float2(0.0f, 0.0f));
    float g10 = dot(float2(cos(a10), sin(a10)), f - float2(1.0f, 0.0f));
    float g01 = dot(float2(cos(a01), sin(a01)), f - float2(0.0f, 1.0f));
    float g11 = dot(float2(cos(a11), sin(a11)), f - float2(1.0f, 1.0f));

    return mix(mix(g00, g10, u.x), mix(g01, g11, u.x), u.y);
}

static inline float bld_caustics(float2 p, float phase) {
    // Dual-octave rotated gradient noise (36.87 deg rotation kills axial grid bias).
    const float2x2 rot = float2x2(float2(0.8f, -0.6f), float2(0.6f, 0.8f));
    float2 drift1 = float2(cos(phase), sin(phase)) * 0.24f;
    float2 drift2 = float2(cos(-phase + 1.3f), sin(-phase + 1.3f)) * 0.18f;
    float n1 = bld_grad_noise_periodic(p + drift1, phase);
    float n2 = bld_grad_noise_periodic(rot * (p * 1.93f) + float2(7.3f, -4.1f) + drift2, phase * 2.0f);
    return 0.62f * n1 + 0.38f * n2;
}

static inline float2 bld_marbled_blood(float2 p, float phase) {
    // Fast 2-pass domain-warped fBm (exact 8.0s seamless loop via integer-harmonic phase).
    // Returns float2(plasma_density [0..1], glowing_scarlet_vein [0..1]).
    const float2x2 rot = float2x2(float2(0.8f, -0.6f), float2(0.6f, 0.8f));
    float2 drift_a = float2(cos(phase), sin(phase)) * 0.28f;
    float2 drift_b = float2(cos(-phase + 1.7f), sin(-phase + 1.7f)) * 0.24f;
    float qx = bld_grad_noise_periodic(p + drift_a, phase);
    float qy = bld_grad_noise_periodic(rot * (p * 1.18f) + float2(5.2f, -3.7f) + drift_b, phase);
    float2 q = float2(qx, qy);

    float2 wp = p * 1.48f + q * 1.22f;
    float n_body = bld_grad_noise_periodic(wp + drift_b * 0.72f, phase);
    float n_vein = bld_grad_noise_periodic(rot * (wp * 1.86f) + float2(-2.9f, 6.4f) + drift_a * 0.60f, phase * 2.0f);

    // Soft cloudy blood currents + organic marbled veins (viscous plasma, never sharp laser lines)
    float plasma = smoothstep(-0.48f, 0.54f, 0.68f * n_body + 0.32f * n_vein);
    float vein   = pow(clamp(1.0f - abs(n_vein * 1.15f + n_body * 0.48f), 0.0f, 1.0f), 2.1f);
    return float2(plasma, vein);
}

// ============================================================================
// Fullscreen Triangle Vertex Shader (no vertex buffer needed)
// ============================================================================

vertex BldVertexOut bld_fullscreen_vertex(uint vid [[vertex_id]]) {
    float2 pos;
    if (vid == 0) {
        pos = float2(-1.0f, -1.0f);
    } else if (vid == 1) {
        pos = float2( 3.0f, -1.0f);
    } else {
        pos = float2(-1.0f,  3.0f);
    }

    BldVertexOut out;
    out.position = float4(pos, 0.0f, 1.0f);
    // Flip Y so uv.y = 0 at top edge, matching AppKit flipped coords / pointer_uv.
    out.uv = float2((pos.x + 1.0f) * 0.5f, 1.0f - (pos.y + 1.0f) * 0.5f);
    return out;
}

// ============================================================================
// Backdrop Fragment Shader (volumetric obsidian spotlight, drag glow, pulses)
// ============================================================================

fragment float4 bld_backdrop_fragment(
    BldVertexOut in [[stage_in]],
    constant BldShaderUniforms& u [[buffer(0)]]
) {
    const float2 vp = max(u.viewport_px, float2(1.0f));
    const float2 uv = clamp(in.uv, 0.0f, 1.0f);
    const float  aspect = vp.x / vp.y;
    const float  reduced = saturate(u.reduce_motion);
    const float  drag = saturate(u.drag_amount);
    const float  pulse_done = saturate(u.pulse_done);
    const float  pulse_err = saturate(u.pulse_error);
    const float  phase = u.time * kOmega; // Seamless over 0..8.0s

    // Deep velvety obsidian base (#090708)
    float3 col = kBgObsidian;

    if (reduced > 0.5f) {
        // Static restrained top crimson spotlight over clean obsidian (zero drift/noise)
        float2 d_top = (uv - float2(0.50f, 0.04f)) * float2(aspect * 0.62f, 1.45f);
        float  spot = exp(-dot(d_top, d_top) / 0.36f);
        col += kAccentDeep * (0.28f * spot);

        float2 vc = (uv - float2(0.50f, 0.56f)) * float2(aspect * 0.85f, 1.0f);
        float  vig = smoothstep(0.45f, 1.15f, length(vc));
        col = mix(col, kBgObsidian * 0.88f, vig * 0.55f);
    } else {
        // Subtle breathing modulation (+/- 4%, 1 cycle per 8.0s)
        float breath = 1.0f + 0.04f * sin(phase);

        // Primary top warm-crimson volumetric spotlight bloom (pin1_bento / pin5_fintech)
        float2 spot_center = float2(0.50f + 0.028f * sin(phase),
                                    0.03f + 0.014f * cos(phase));
        float2 d_spot = (uv - spot_center) * float2(aspect * 0.56f, 1.65f);
        float  spot_wide = exp(-dot(d_spot, d_spot) / 0.44f);
        float2 d_core = (uv - spot_center) * float2(aspect * 0.78f, 2.05f);
        float  spot_core = exp(-dot(d_core, d_core) / 0.16f);

        // Secondary off-axis deep wine lobe for asymmetric atmospheric depth
        float2 lobe_c = float2(0.82f + 0.032f * cos(phase),
                               0.12f + 0.024f * sin(phase));
        float2 d_lobe = (uv - lobe_c) * float2(aspect * 0.72f, 1.40f);
        float  lobe = exp(-dot(d_lobe, d_lobe) / 0.34f);

        // Faint lower-left ember grounding (keeps bottom edges rich obsidian, never grey)
        float2 low_c = float2(0.14f - 0.020f * sin(phase),
                              0.92f + 0.018f * cos(phase));
        float2 d_low = (uv - low_c) * float2(aspect * 0.85f, 1.50f);
        float  low_lobe = exp(-dot(d_low, d_low) / 0.40f);

        // Seamless rotated gradient-noise volumetric caustics gated strictly by spotlight
        float2 caust_uv = (uv - float2(0.5f, 0.0f)) * float2(aspect * 2.15f, 2.85f);
        float  c_raw = bld_caustics(caust_uv, phase);
        float  c_wisp = pow(clamp(0.52f + 0.80f * c_raw, 0.0f, 1.0f), 2.1f);
        float  caustic_mod = mix(0.76f, 1.38f, c_wisp);

        col += kAccentDeep * (0.40f * spot_wide * breath * caustic_mod);
        col += kSpotCrimson * (0.105f * spot_core * breath * mix(0.85f, 1.25f, c_wisp));
        col += kAccentDeep * (0.20f * lobe * (2.0f - breath) * caustic_mod);
        col += kLobeWarm * (0.16f * low_lobe);

        // Whisper-light warm-rose top glass reflection line along top window edge
        float top_px = uv.y * vp.y;
        float top_sheen = exp(-top_px / 2.2f);
        float top_spread = exp(-pow((uv.x - spot_center.x) * 1.9f, 2.0f));
        col += kBoneSpecular * (0.010f * top_sheen * (0.45f + 0.55f * top_spread));

        // Gentle outer perimeter falloff so lower/outer corners settle cleanly into #090708
        float2 vig_uv = (uv - float2(0.50f, 0.42f)) * float2(1.12f, 1.22f);
        float  vig = smoothstep(0.42f, 1.25f, length(vig_uv));
        col = mix(col, kBgObsidian * 0.85f, vig * 0.48f);
    }

    // Distance to rounded window perimeter (scaled heuristically across 1x..2x DPI)
    const float  min_dim = min(vp.x, vp.y);
    const float  corner_r = clamp(min_dim * 0.034f, 10.0f, 22.0f);
    const float2 px_center = (uv - float2(0.5f)) * vp;
    const float  sd_edge = bld_sd_rounded_box(px_center, vp * 0.5f - float2(1.0f), corner_r);
    const float  inset = max(-sd_edge, 0.0f);

    // Tactile magnetic drag-over lighting
    if (drag > 0.001f) {
        if (reduced > 0.5f) {
            // Static darkened scrim + crisp rose-cream/crimson rim
            col = mix(col, kBgObsidian, 0.36f * drag);
            float rim = 1.0f - smoothstep(1.2f, 2.4f, inset);
            float top_bias = 1.0f - smoothstep(0.0f, 0.35f, uv.y);
            float3 rim_col = mix(kAccentPrimary, kRoseCream, 0.45f * top_bias);
            col = mix(col, rim_col, rim * 0.80f * drag);
        } else {
            // Calm darkening scrim so drop target reads cleanly
            col = mix(col, kBgObsidian, 0.40f * drag);

            // Cursor-tracking luminous crimson radial wake: exp(-d / 0.18)
            float2 ptr = clamp(u.pointer_uv, 0.0f, 1.0f);
            float2 p_delta = (uv - ptr) * float2(aspect, 1.0f);
            float  p_dist = length(p_delta);
            float  halo = exp(-p_dist / 0.18f);
            float  soft_core = halo * halo;
            col += kHalo * (0.40f * halo * drag);
            col += kRoseCream * (0.036f * soft_core * drag);

            // Crisp rose-cream #ff9482 top/rim glass edge illumination + crease-free crimson bleed
            float stroke_px = clamp(min_dim * 0.0048f, 1.6f, 3.2f);
            float bleed_px  = clamp(min_dim * 0.052f, 14.0f, 34.0f);
            float core_rim  = 1.0f - smoothstep(stroke_px * 0.45f, stroke_px * 1.15f, inset);
            // Smooth large-radius SDF removes 45-degree corner miter creases from soft inner glow.
            float sd_soft = bld_sd_rounded_box(px_center, vp * 0.5f, corner_r + bleed_px * 2.4f);
            float soft_rim = exp(-max(-sd_soft, 0.0f) / bleed_px);

            // Boost edge radiance along top rim and nearest pointer direction (pin3_darkweb feel)
            float top_edge_boost = exp(-uv.y / 0.22f);
            float ptr_edge_boost = exp(-p_dist / 0.46f);
            float edge_focus = clamp(0.40f + 0.40f * top_edge_boost + 0.42f * ptr_edge_boost, 0.0f, 1.0f);

            col += kHalo * (0.28f * soft_rim * mix(0.65f, 1.25f, edge_focus) * drag);
            col = mix(col, kRoseCream, clamp(core_rim * 0.88f * edge_focus * drag, 0.0f, 0.92f));

            // Razor-fine warm top glass catchlight spanning across the drag-over rim
            float top_catch = exp(-(uv.y * vp.y) / 3.0f) * smoothstep(0.0f, 0.2f, uv.x) * (1.0f - smoothstep(0.8f, 1.0f, uv.x));
            col += kRoseCream * (0.048f * top_catch * drag);
        }
    }

    // Completion shimmer: restrained emerald-sage (#34c77b) top/rim specular glint
    if (pulse_done > 0.001f && reduced <= 0.5f) {
        float sweep_pos = mix(-0.12f, 1.12f, 1.0f - pulse_done);
        float sweep_band = exp(-pow((uv.x - sweep_pos) * 4.4f, 2.0f));
        float rim_band = exp(-inset / max(6.0f, min_dim * 0.018f));
        float top_band = exp(-uv.y / 0.22f);
        float env = pulse_done * (1.0f - 0.25f * (1.0f - pulse_done));
        col += kEmeraldSage * (0.095f * env * rim_band * (0.28f + 0.72f * sweep_band) * (0.35f + 0.65f * top_band));
    }

    // Error edge pulse: restrained crease-free dark amber-crimson perimeter beat
    if (pulse_err > 0.001f && reduced <= 0.5f) {
        float t_norm = 1.0f - pulse_err;
        float beat = pow(max(sin(t_norm * kTau), 0.0f), 1.5f);
        float damped = mix(pulse_err * 0.26f, beat * pulse_err, 0.80f);
        float err_bleed = max(18.0f, min_dim * 0.085f);
        float sd_err = bld_sd_rounded_box(px_center, vp * 0.5f, corner_r + err_bleed * 2.2f);
        float vig_edge = exp(-max(-sd_err, 0.0f) / err_bleed);
        col = mix(col, kErrorEdge, clamp(0.14f * damped * vig_edge, 0.0f, 0.16f));
    }

    // Static completion / error hairline tint under Reduce Motion
    if (reduced > 0.5f && (u.mode == 2u || u.mode == 3u)) {
        float static_rim = 1.0f - smoothstep(1.0f, 2.2f, inset);
        float top_weight = (u.mode == 2u) ? (0.30f + 0.70f * exp(-uv.y / 0.26f)) : 0.85f;
        float3 tint = (u.mode == 2u) ? kEmeraldSage : kErrorEdge;
        col = mix(col, tint, static_rim * 0.26f * top_weight);
    }

    // Mode 4: Full-window rising / draining Leech marbled blood-fluid behind UI
    if (u.mode == 4u) {
        const float fill_p = clamp(u.progress, 0.0f, 1.0f);
        const float vel_signed = clamp(u.velocity, -1.0f, 1.0f); // + rising, - draining
        const float vel_mag = abs(vel_signed);
        const float surface_active = smoothstep(0.002f, 0.032f, fill_p) * (1.0f - smoothstep(0.968f, 0.999f, fill_p));
        const float base_y = 1.0f - fill_p;
        const float aa_y = max(1.25f / vp.y, 0.0015f);

        float water_y = base_y;
        float wake_glow = 0.0f;
        if (reduced <= 0.5f) {
            // 3-harmonic shallow-water dispersion wave (integer cycles 2/3/5 per 8.0s -> seamless wrap)
            const float xc = uv.x - 0.5f;
            const float amp_px = (5.5f + 17.0f * vel_mag) * surface_active;
            const float h0 = 0.52f * sin(uv.x * kTau * 1.0f + phase * 2.0f);
            const float h1 = 0.30f * cos(uv.x * kTau * 2.0f - phase * 3.0f + 0.9f);
            const float h2 = 0.18f * sin(uv.x * kTau * 3.0f + phase * 5.0f + 1.8f);
            // Rising pushes center slightly upward; draining pulls a concave suction dip + gentle tilt.
            const float dome_px = (1.0f - 4.0f * xc * xc) * (-vel_signed * 14.0f) * surface_active;
            const float drain_bias = max(-vel_signed, 0.0f);
            const float tilt_px = xc * (16.0f * drain_bias * (0.55f + 0.45f * cos(phase * 2.0f))
                                        + 8.0f * vel_signed * sin(phase * 2.0f)) * surface_active;

            // Pointer-reactive crest wake (uses pointer_uv near waterline)
            float2 ptr = clamp(u.pointer_uv, 0.0f, 1.0f);
            float  p_near_y = exp(-pow((ptr.y - base_y) / 0.28f, 2.0f));
            float  pdx = (uv.x - ptr.x) / 0.14f;
            float  p_env = (1.0f - pdx * pdx) * exp(-0.5f * pdx * pdx);
            float  ptr_strength = clamp(0.18f + 0.82f * drag, 0.0f, 1.0f) * p_near_y * surface_active;
            float  wake_px = -p_env * (12.0f * ptr_strength);
            wake_glow = exp(-pdx * pdx * 0.8f) * ptr_strength;

            water_y = base_y + ((h0 + h1 + h2) * amp_px + dome_px + tilt_px + wake_px) / vp.y;
        }

        const float fluid_mask = (fill_p > 0.001f) ? smoothstep(water_y - aa_y, water_y + aa_y, uv.y) : 0.0f;
        const float above_px = max(water_y - uv.y, 0.0f) * vp.y;
        const float below_px = max(uv.y - water_y, 0.0f) * vp.y;

        // Smoky dark air-chamber reflection bounce glow above waterline
        if (fill_p > 0.001f) {
            float bounce_w = (reduced > 0.5f) ? 20.0f : (38.0f + 28.0f * vel_mag + 14.0f * wake_glow);
            float bounce = exp(-above_px / bounce_w) * surface_active;
            col = mix(col, kHeadspace, 0.35f * (1.0f - fluid_mask));
            col += kBloodCurrent * (0.24f * bounce);
            col += kCrestScarlet * ((0.09f + 0.10f * wake_glow) * exp(-above_px / 11.0f) * surface_active);
        }

        // Leech domain-warped marbled blood plasma (#330308 clots -> #b81224 currents -> #ee2b3c veins)
        float depth_n = clamp((uv.y - water_y) / max(1.0f - water_y, 0.08f), 0.0f, 1.0f);
        float subsurface = exp(-below_px / (52.0f + 26.0f * vel_mag));
        float2 marble_p = float2(uv.x * aspect * 2.1f, (uv.y + 0.14f * fill_p) * 2.35f);
        float2 mv = bld_marbled_blood(marble_p, (reduced > 0.5f) ? 0.0f : phase);
        float3 fluid = mix(kBloodClot, kBloodCurrent, smoothstep(0.08f, 0.85f, mv.x) * (1.0f - 0.36f * depth_n));
        fluid = mix(fluid, kFluidDeep, smoothstep(0.56f, 1.0f, depth_n) * (0.70f - 0.25f * mv.x));
        fluid += kBloodVein * (mv.y * (0.34f + 0.24f * subsurface) * (1.0f - 0.40f * depth_n));
        fluid = mix(fluid, kCrestScarlet, clamp(0.46f * subsurface * surface_active * (0.65f + 0.35f * mv.x), 0.0f, 0.72f));

        if (reduced <= 0.5f && vel_mag > 0.03f && fill_p > 0.06f) {
            // Subtle velocity-gated rising micro-bubbles inside the marbled fluid
            float b_vis = smoothstep(0.03f, 0.26f, vel_mag) * mix(0.45f, 1.0f, step(0.0f, vel_signed));
            float b_glow = 0.0f;
            for (int bi = 0; bi < 10; ++bi) {
                float fi = float(bi);
                float seed_x = fract(0.11f + fi * 0.197f);
                float bx = clamp(seed_x + 0.025f * sin(phase + fi * 1.9f), 0.05f, 0.95f);
                float cycle_mult = 1.0f + float(bi % 3);
                float by_rel = fract(-u.time * (cycle_mult / kLoopSeconds) + fi * 0.273f);
                float by = mix(water_y + 0.035f, 0.985f, by_rel);
                float2 bd = float2((uv.x - bx) * vp.x, (uv.y - by) * vp.y);
                float br = 2.0f + 1.4f * float(bi % 3);
                float r2 = dot(bd, bd) / (br * br);
                float b_ring = exp(-pow(sqrt(r2) - 0.72f, 2.0f) / 0.18f) * 0.65f + exp(-r2 * 1.3f) * 0.35f;
                b_glow += b_ring * smoothstep(water_y, water_y + 0.06f, by);
            }
            fluid += kCrestHighlight * (0.050f * b_glow * b_vis);
        }

        // Curved left/right glass wall AO + soft bottom depth + faint outer glass rim reflection
        const float wall_x = min(uv.x, 1.0f - uv.x);
        const float wall_ao = 0.62f + 0.38f * smoothstep(0.0f, 0.14f, wall_x);
        const float btm_ao = 0.76f + 0.24f * smoothstep(0.0f, 0.10f, 1.0f - uv.y);
        fluid *= wall_ao * btm_ao;
        fluid += kCrestHighlight * (0.042f * exp(-(wall_x * vp.x) / 4.5f) * (1.0f - 0.5f * depth_n));

        // Backlit glowing scarlet (#ff5a52) + translucent rose-cream (#ff9b8e) meniscus lip
        const float lip_w = (reduced > 0.5f) ? 2.6f : (4.0f + 3.2f * vel_mag + 2.5f * wake_glow);
        const float lip_outer = exp(-below_px / lip_w) * surface_active;
        const float lip_core = exp(-below_px / 1.9f) * surface_active;
        fluid = mix(fluid, kCrestScarlet, clamp(0.54f * lip_outer, 0.0f, 0.76f));
        fluid = mix(fluid, kCrestHighlight, clamp((0.50f + 0.24f * wake_glow) * lip_core, 0.0f, 0.90f));

        col = mix(col, fluid, fluid_mask);
        if (fill_p > 0.001f) {
            float crest_glow = exp(-abs(uv.y - water_y) * vp.y / 2.6f) * surface_active;
            col += kCrestHighlight * ((0.16f + 0.14f * wake_glow) * crest_glow);
        }
    } else if (u.mode == 5u) {
        // Mode 5: Full-window 100% Leech marbled blood-crimson celebration glass behind big hero stats
        float v_grad = smoothstep(1.0f, 0.0f, uv.y);
        float2 sc = (uv - float2(0.5f)) * float2(aspect, 1.0f);
        float  r2 = dot(sc, sc);
        float2 swirl_p = sc * 2.15f;
        if (reduced <= 0.5f) {
            float ang = 0.42f * sin(phase) * exp(-r2 * 1.2f);
            float ca = cos(ang), sa = sin(ang);
            swirl_p = float2(ca * sc.x - sa * sc.y, sa * sc.x + ca * sc.y) * 2.15f;
        }
        float2 mv = bld_marbled_blood(swirl_p, (reduced > 0.5f) ? 0.0f : phase);
        float3 fluid = mix(kBloodClot, kBloodCurrent, smoothstep(0.06f, 0.88f, mv.x) * (0.58f + 0.42f * v_grad));
        fluid = mix(fluid, kFluidDeep, (1.0f - v_grad) * 0.45f * (1.0f - 0.35f * mv.x));
        fluid += kBloodVein * (mv.y * (0.28f + 0.24f * v_grad));
        fluid += kCrestScarlet * (0.14f * mv.x * smoothstep(0.68f, 1.0f, v_grad));

        // Curved glass wall AO & crisp top specular bevel
        const float wall_x = min(uv.x, 1.0f - uv.x);
        const float wall_ao = 0.62f + 0.38f * smoothstep(0.0f, 0.14f, wall_x);
        const float btm_ao = 0.72f + 0.28f * smoothstep(0.0f, 0.20f, 1.0f - uv.y);
        fluid *= wall_ao * btm_ao;

        const float top_px = uv.y * vp.y;
        fluid += kCrestScarlet * (0.08f * exp(-uv.y / 0.18f));
        fluid += kCrestHighlight * (0.24f * exp(-top_px / 2.6f));
        fluid += kCrestHighlight * (0.042f * exp(-(wall_x * vp.x) / 4.5f) * (0.35f + 0.65f * v_grad));

        // Subtle darker central radial vignette so big bone-white New York serif stats pop sharply
        const float2 vc = (uv - float2(0.50f, 0.48f)) * float2(aspect * 0.90f, 1.12f);
        const float  center_vig = exp(-dot(vc, vc) / 0.24f);
        col = mix(fluid, kBgObsidian, 0.54f * center_vig);
    }

    return float4(bld_finalize_rgb(col, in.position.xy), 1.0f);
}

// ============================================================================
// Liquid Crimson-Glass Progress Vessel Fragment Shader
// ============================================================================

fragment float4 bld_progress_fragment(
    BldVertexOut in [[stage_in]],
    constant BldShaderUniforms& u [[buffer(0)]]
) {
    const float2 vp = max(u.viewport_px, float2(1.0f));
    const float2 uv = clamp(in.uv, 0.0f, 1.0f);
    const float  reduced = saturate(u.reduce_motion);
    const float  velocity = saturate(u.velocity);
    const float  pulse_done = saturate(u.pulse_done);
    const float  pulse_err = saturate(u.pulse_error);
    const float  phase = u.time * kOmega;
    const bool   is_indeterminate = (u.progress < 0.0f);
    const float  prog = is_indeterminate ? 0.0f : clamp(u.progress, 0.0f, 1.0f);
    const bool   state_done  = (u.mode == 2u);
    const bool   state_error = (u.mode == 3u);

    // Rounded capsule SDF spanning the bar viewport (1 px inset for clean AA edge)
    const float2 half_ext = max(vp * 0.5f - float2(1.0f), float2(1.0f));
    const float  pill_r = half_ext.y;
    const float2 p = (uv - float2(0.5f)) * vp;
    const float  sd = bld_sd_rounded_box(p, half_ext, pill_r);

    const float mask = 1.0f - smoothstep(-0.75f, 0.75f, sd);
    if (mask <= 0.001f) {
        return float4(0.0f);
    }

    // Inward glass wall ambient occlusion (gives thick curved-vessel depth)
    const float rim_ao_y = 0.66f + 0.34f * smoothstep(0.0f, 0.24f, min(uv.y, 1.0f - uv.y));
    const float end_ao_x = 0.78f + 0.22f * smoothstep(0.0f, min(0.10f, pill_r / vp.x * 1.4f), min(uv.x, 1.0f - uv.x));
    const float glass_ao = rim_ao_y * end_ao_x;

    // Horizontal text-legibility dimming band: 1.0 - 0.54 * textBand on text-bearing bars
    const float text_scale = smoothstep(14.0f, 22.0f, vp.y);
    const float text_band = smoothstep(0.12f, 0.34f, uv.y) * (1.0f - smoothstep(0.68f, 0.90f, uv.y));
    const float text_dim = 1.0f - 0.54f * text_band * text_scale;

    // Subtle recessed obsidian glass trough background
    float3 track_col = mix(kBgObsidian * 1.15f, kBgSurface * 0.92f, 1.0f - uv.y * 0.75f);
    track_col *= mix(0.74f, 1.0f, smoothstep(0.0f, 0.28f, uv.y));
    // Whisper-light top inner specular inside empty cavity
    float cavity_spec = exp(-(uv.y * vp.y) / 2.6f);
    track_col += kBoneSpecular * (0.006f * cavity_spec);

    float3 fill_col = track_col;
    float  fill_mask = 0.0f;

    // Precompute detail-size gate so thin <=12px tubes stay crisp without noise clutter
    const float detail_gate = smoothstep(9.0f, 28.0f, vp.y);
    const float depth_grad = smoothstep(0.96f, 0.06f, uv.y);

    if (reduced > 0.5f) {
        // Full Reduce Motion static fallback: zero waves, zero caustics, zero pulses
        if (state_done) {
            // Rich dark crimson-glass vessel + quiet emerald-sage top-edge glint (NO neon slab)
            fill_mask = 1.0f;
            float3 done_body = mix(kDoneDeep, kDoneRich, depth_grad * 0.85f);
            done_body = mix(done_body, kDoneCrest, smoothstep(0.68f, 1.0f, depth_grad) * 0.45f);
            done_body *= glass_ao * text_dim;
            float top_glint = exp(-(uv.y * vp.y) / 2.8f);
            done_body += kEmeraldGlint * (0.14f * top_glint);
            fill_col = done_body;
        } else if (state_error) {
            fill_mask = (prog > 0.0f) ? (1.0f - smoothstep(prog - 0.003f, prog + 0.003f, uv.x)) : 1.0f;
            float3 err_body = mix(kErrorDeep, kErrorEmber, depth_grad * 0.85f);
            err_body *= glass_ao * text_dim;
            err_body += kErrorAmber * (0.10f * exp(-(uv.y * vp.y) / 3.0f));
            fill_col = err_body;
        } else if (is_indeterminate) {
            fill_mask = 1.0f;
            float3 ind_body = mix(kLiquidDeep, kLiquidRich, depth_grad * 0.80f);
            ind_body *= glass_ao * text_dim;
            fill_col = ind_body;
        } else {
            float aa = max(1.5f / vp.x, 0.002f);
            fill_mask = (prog > 0.001f) ? (1.0f - smoothstep(prog - aa, prog + aa, uv.x)) : 0.0f;
            float3 act_body = mix(kLiquidDeep, kLiquidRich, depth_grad * 0.78f);
            act_body = mix(act_body, kAccentPrimary, smoothstep(0.72f, 1.0f, uv.x / max(prog, 0.001f)) * 0.35f);
            act_body *= glass_ao * text_dim;
            if (prog > 0.005f && prog < 0.998f) {
                float d_edge_px = max(prog - uv.x, 0.0f) * vp.x;
                act_body = mix(act_body, kRoseCream, 0.65f * exp(-d_edge_px / 2.2f));
            }
            fill_col = act_body;
        }
    } else if (state_done) {
        // Complete state: rich dark crimson-glass vessel + restrained emerald-sage top-edge glint
        fill_mask = 1.0f;
        float2 caust_p = float2(uv.x * (vp.x / max(vp.y, 1.0f)) * 0.85f, uv.y * 2.0f);
        float  caust = pow(clamp(0.50f + 0.70f * bld_caustics(caust_p, phase), 0.0f, 1.0f), 2.2f) * detail_gate;

        float3 done_body = mix(kDoneDeep, kDoneRich, depth_grad * 0.82f + 0.12f * (1.0f - uv.x * 0.35f));
        done_body = mix(done_body, kDoneCrest, smoothstep(0.65f, 1.0f, depth_grad) * (0.35f + 0.30f * caust));
        done_body += kRoseCream * (0.04f * exp(-pow((uv.y - 0.16f) / 0.11f, 2.0f)));
        done_body *= glass_ao * text_dim;

        // Subtle permanent emerald-sage top-edge specular lip + crisp completion shimmer sweep
        // Keep emerald strictly confined to the top glass bevel so red+green never muddies midtones.
        float top_px = uv.y * vp.y;
        float top_lip = exp(-top_px / 2.4f);
        float base_glint = 0.13f * top_lip * (0.55f + 0.45f * sin(uv.x * 3.14159265f));
        float sweep_glint = 0.0f;
        if (pulse_done > 0.001f) {
            float sheen_x = mix(-0.18f, 1.18f, 1.0f - pulse_done);
            float sheen = exp(-pow((uv.x - sheen_x) * 5.2f, 2.0f));
            sweep_glint = 0.36f * sheen * pulse_done * exp(-top_px / 3.8f);
            // Delicate warm rose-bone interior light traveling beneath the specular sweep
            done_body += kBoneSpecular * (0.022f * sheen * pulse_done * (0.35f + 0.65f * depth_grad));
        }
        done_body += kEmeraldGlint * (base_glint + sweep_glint);
        fill_col = done_body;
    } else if (state_error) {
        // Error state: dark amber-crimson glass vessel with restrained damped edge pulse
        float aa = max(1.25f / vp.x, 0.002f);
        fill_mask = (prog > 0.0f) ? (1.0f - smoothstep(prog - aa, prog + aa, uv.x)) : 1.0f;

        float hatch = step(0.58f, fract((uv.x * vp.x + uv.y * vp.y) * 0.072f));
        float3 err_body = mix(kErrorDeep, kErrorEmber, 0.46f + 0.44f * depth_grad);
        err_body = mix(err_body, kErrorAmber, hatch * 0.06f * detail_gate);
        err_body += kErrorAmber * (0.075f * exp(-pow((uv.y - 0.15f) / 0.09f, 2.0f)));
        err_body *= glass_ao * text_dim;

        // Restrained two-beat damped edge glow (never flashing full neon slab)
        if (pulse_err > 0.001f) {
            float t_norm = 1.0f - pulse_err;
            float beat = pow(max(sin(t_norm * kTau), 0.0f), 1.5f);
            float damped = mix(pulse_err * 0.24f, beat * pulse_err, 0.78f);
            float inner_edge = exp(-max(-sd, 0.0f) / 4.0f);
            err_body += kErrorAmber * (0.20f * damped * inner_edge);
        }
        fill_col = err_body;
    } else if (is_indeterminate) {
        // Seamless sweeping crimson-glass energy wave (5 cycles per 8.0s = 1.6s period)
        float sweep = fract(u.time * (5.0f / kLoopSeconds));
        float dist = uv.x - (sweep * 1.44f - 0.22f);
        float core = exp(-(dist * dist) / 0.022f);
        float tail = exp(-max(-dist, 0.0f) * 4.5f) * step(dist, 0.0f);
        float wave = clamp(core + tail * 0.42f, 0.0f, 1.0f);

        float2 caust_p = float2(uv.x * (vp.x / max(vp.y, 1.0f)) * 0.90f, uv.y * 2.1f);
        float  caust = pow(clamp(0.52f + 0.75f * bld_caustics(caust_p, phase * 2.0f), 0.0f, 1.0f), 2.0f) * detail_gate;

        float3 body = mix(kLiquidDeep, kLiquidRich, smoothstep(0.0f, 0.70f, wave) * (0.75f + 0.25f * depth_grad));
        body = mix(body, kLiquidFresh, core * (0.68f + 0.22f * caust));
        body *= glass_ao * text_dim;
        body += kRoseCream * (pow(core, 3.0f) * 0.34f * exp(-pow((uv.y - 0.28f) / 0.28f, 2.0f)));

        fill_col = body;
        fill_mask = smoothstep(0.04f, 0.28f, wave);
    } else {
        // Active liquid fill (mode == 1): 3-harmonic shallow-water dispersion meniscus wave
        const float wave_y = uv.y - 0.5f;
        const float amp_px = mix(1.0f, 5.2f, velocity);
        // Dispersion-inspired integer harmonics (2, 3, 5 cycles per 8.0s -> seamless wrap)
        const float h0 = 0.52f * sin(wave_y * kTau * 1.0f + phase * 2.0f);
        const float h1 = 0.31f * cos(wave_y * kTau * 2.0f - phase * 3.0f + 0.8f);
        const float h2 = 0.17f * sin(wave_y * kTau * 3.0f + phase * 5.0f + 1.9f);
        // Soft convex capillary curve (slightly leads at center, hugs glass walls)
        const float curve_px = (1.0f - 4.0f * wave_y * wave_y) * (1.8f + 1.1f * velocity);
        const float edge_active = step(0.01f, prog) * step(prog, 0.995f);
        const float edge_x = prog + (((h0 + h1 + h2) * amp_px + curve_px) / vp.x) * edge_active;

        const float aa = max(1.25f / vp.x, 0.002f);
        fill_mask = (prog > 0.001f) ? (1.0f - smoothstep(edge_x - aa, edge_x + aa, uv.x)) : 0.0f;

        // Internal dual-octave rotated gradient-noise caustics
        float2 caust_p = float2(uv.x * (vp.x / max(vp.y, 1.0f)) * 0.95f, uv.y * 2.2f);
        float  c_raw = bld_caustics(caust_p, phase);
        float  caust = pow(clamp(0.54f + 0.82f * c_raw, 0.0f, 1.0f), 2.1f) * detail_gate;

        // Vertical + horizontal crimson-glass gradient (#36020b -> #ad0d1f -> #ef2430)
        float lead_grad = (prog > 0.001f) ? clamp(uv.x / max(prog, 0.001f), 0.0f, 1.0f) : 0.0f;
        float3 liquid = mix(kLiquidDeep, kLiquidRich, depth_grad * 0.82f + 0.18f * lead_grad);
        liquid = mix(liquid, kLiquidFresh, smoothstep(0.30f, 1.0f, lead_grad) * (0.40f + 0.50f * depth_grad));
        liquid += kLiquidFresh * (0.14f * caust * (0.45f + 0.55f * depth_grad));

        // Subtle rising velocity micro-bubbles strictly while throughput stirs (velocity > 0.03)
        if (velocity > 0.03f && vp.y >= 14.0f) {
            float b_vis = smoothstep(0.03f, 0.25f, velocity);
            float b_glow = 0.0f;
            for (int bi = 0; bi < 4; ++bi) {
                float fi = float(bi);
                float bx = fract(0.17f + fi * 0.23f + 0.04f * sin(phase + fi * 1.7f)) * max(prog, 0.05f);
                float by = fract(-u.time * (1.0f / kLoopSeconds) * (1.0f + float(bi % 2)) + fi * 0.31f);
                float2 bd = float2((uv.x - bx) * vp.x, (uv.y - by) * vp.y);
                float br = 1.6f + 0.6f * float(bi % 2);
                b_glow += exp(-dot(bd, bd) / (br * br)) * 0.5f;
            }
            liquid += kRoseCream * (0.09f * b_glow * b_vis);
        }

        // Apply curved-vessel AO and center horizontal text-legibility dimming band
        liquid *= glass_ao * text_dim;

        // Top glass specular streak + subtle warm rose-cream sheen near upper rim
        float top_spec = exp(-pow((uv.y - 0.14f) / 0.08f, 2.0f));
        liquid += kRoseCream * (0.16f * top_spec * (0.65f + 0.35f * velocity));

        // Translucent warm rose-cream meniscus lip (#ff9482) along advancing crest
        if (prog > 0.005f && prog < 0.998f) {
            float d_edge_px = max(edge_x - uv.x, 0.0f) * vp.x;
            float lip = exp(-d_edge_px / (2.2f + 2.2f * velocity));
            float lip_strength = clamp(lip * (0.62f + 0.28f * velocity), 0.0f, 0.88f);
            liquid = mix(liquid, kRoseCream, lip_strength);

            // Soft crimson air-glow bleeding slightly into the empty glass cavity ahead of crest
            float ahead_px = max(uv.x - edge_x, 0.0f) * vp.x;
            float air_glow = exp(-ahead_px / (7.5f + 4.0f * velocity)) * step(edge_x, uv.x);
            track_col += kHalo * (0.28f * air_glow * (0.6f + 0.4f * velocity));
        }

        fill_col = liquid;
    }

    // Compose liquid fill inside recessed dark-glass cavity
    float3 col = mix(track_col, fill_col, clamp(fill_mask, 0.0f, 1.0f));

    // Crisp 1 px glass bevel border (brighter warm specular along top, grounded bottom)
    float border_mask = 1.0f - smoothstep(0.0f, 1.25f, abs(sd + 0.5f));
    float top_rim_grad = smoothstep(0.75f, 0.0f, uv.y);
    float3 border_col = mix(kBorderSubtle * 0.72f, kBoneSpecular * 0.14f, top_rim_grad * 0.55f);

    if (state_done) {
        // Restrained emerald-sage top hairline glint along complete vessel rim
        float glint_mix = 0.26f + 0.40f * pulse_done;
        border_col = mix(border_col, kEmeraldSage, glint_mix * top_rim_grad);
    } else if (state_error) {
        float err_mix = 0.45f + 0.28f * pulse_err;
        border_col = mix(border_col, kErrorEdge, err_mix);
    } else if (is_indeterminate || prog > 0.01f) {
        border_col = mix(border_col, kRoseCream * 0.35f, 0.22f * top_rim_grad);
    }
    col = mix(col, border_col, border_mask * 0.85f);

    return float4(bld_finalize_rgb(col, in.position.xy), mask);
}

// ============================================================================
// Instanced Leech Blood Treemap Tile Shaders (single draw call, 80 B/instance)
// ============================================================================

struct BldTileInstance {
    float4 rect_px;         // Offset  0: x, y, w, h in view pixels (top-left origin)
    float4 view_and_time;   // Offset 16: view_w, view_h, time_sec (0..8.0s), reduce_motion
    float4 state;           // Offset 32: fill_level [0..1], phase, hover [0..1], selected [0..1]
    float4 pointer;         // Offset 48: local_px_x, local_px_y, pointer_vel_x [-1..1], is_unsafe [0..1]
    float4 style;           // Offset 64: corner_radius_px, headspace_tint, intensity, reserved
};

struct BldTileVaryings {
    float4 position [[position]];
    float2 local_px;
    float4 rect_px       [[flat]];
    float4 view_and_time [[flat]];
    float4 state         [[flat]];
    float4 pointer       [[flat]];
    float4 style         [[flat]];
};

vertex BldTileVaryings bld_tile_blood_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant BldTileInstance* instances [[buffer(0)]]
) {
    const BldTileInstance inst = instances[iid];
    const float2 view_sz = max(inst.view_and_time.xy, float2(1.0f));
    const float  hov = saturate(inst.state.z);
    const float  sel = saturate(inst.state.w);
    // Expand quad slightly on hover/select so soft outer crimson halo never clips.
    const float  pad = (sel > 0.001f || hov > 0.001f) ? 8.0f : 2.0f;

    // Two CCW triangles: (0,0), (1,0), (0,1), (0,1), (1,0), (1,1)
    float2 corner;
    if (vid == 0u || vid == 3u) {
        corner = float2(0.0f, 0.0f);
    } else if (vid == 1u || vid == 4u) {
        corner = float2(1.0f, 0.0f);
    } else {
        corner = float2(1.0f, 1.0f);
    }
    if (vid == 2u || vid == 3u) {
        corner = float2(0.0f, 1.0f);
    }

    const float2 local_px = mix(float2(-pad), inst.rect_px.zw + float2(pad), corner);
    const float2 view_px  = inst.rect_px.xy + local_px;
    const float2 ndc = float2((view_px.x / view_sz.x) * 2.0f - 1.0f,
                              1.0f - (view_px.y / view_sz.y) * 2.0f);

    BldTileVaryings out;
    out.position = float4(ndc, 0.0f, 1.0f);
    out.local_px = local_px;
    out.rect_px = inst.rect_px;
    out.view_and_time = inst.view_and_time;
    out.state = inst.state;
    out.pointer = inst.pointer;
    out.style = inst.style;
    return out;
}

fragment float4 bld_tile_blood_fragment(BldTileVaryings in [[stage_in]]) {
    const float2 sz = in.rect_px.zw;
    if (sz.x < 1.0f || sz.y < 1.0f) {
        return float4(0.0f);
    }

    const float  time_sec  = in.view_and_time.z;
    const float  reduced   = saturate(in.view_and_time.w);
    const float  phase     = time_sec * kOmega;
    const float  fill_lvl  = clamp(in.state.x, 0.04f, 0.96f);
    const float  tile_ph   = in.state.y;
    const float  hover     = saturate(in.state.z);
    const float  selected  = saturate(in.state.w);
    const float2 ptr_local = in.pointer.xy;
    const float  ptr_vx    = clamp(in.pointer.z, -1.0f, 1.0f);
    const float  is_unsafe = step(0.5f, in.pointer.w);
    const float  corner_r  = clamp(in.style.x > 0.01f ? in.style.x : min(sz.x, sz.y) * 0.08f, 2.0f, 12.0f);
    const float  hs_tint   = saturate(in.style.y);
    const float  intensity = (in.style.z > 0.001f) ? clamp(in.style.z, 0.25f, 2.0f) : 1.0f;

    const float2 lp = in.local_px;
    const float2 uv = lp / sz;
    const float  sd = bld_sd_rounded_box(lp - sz * 0.5f, max(sz * 0.5f - float2(0.5f), float2(0.5f)), corner_r);

    // Outer crimson selection / hover halo blended seamlessly under rounded edge
    const float  halo_strength = max(selected * 0.58f, hover * 0.28f);
    const float  halo_fall = (halo_strength > 0.001f && sd <= 8.0f)
        ? clamp(exp(-max(sd, 0.0f) / (selected > 0.01f ? 3.4f : 2.6f)) * halo_strength, 0.0f, 0.68f)
        : 0.0f;
    const float3 halo_col = mix(kBloodCurrent, kCrestScarlet, selected * 0.35f + is_unsafe * 0.25f);
    const float  mask = 1.0f - smoothstep(-0.75f, 0.75f, sd);
    if (mask <= 0.001f) {
        if (halo_fall <= 0.001f) {
            return float4(0.0f);
        }
        return float4(bld_finalize_rgb(halo_col, in.position.xy), halo_fall);
    }

    // Upper smoky obsidian air chamber (#0f0507) with subtle top glass shadow
    float3 chamber = mix(kHeadspace, kBgObsidian * 1.15f, clamp(uv.y * 0.9f + hs_tint * 0.25f, 0.0f, 1.0f));
    chamber *= 0.80f + 0.20f * smoothstep(0.0f, 0.16f, uv.y);
    chamber += kBoneSpecular * (0.012f * exp(-lp.y / 2.4f));
    if (is_unsafe > 0.5f) {
        chamber = mix(chamber, float3(0.045f, 0.007f, 0.006f), 0.55f);
    }

    // Rippling waterline + cursor-reactive wave wake / stir
    const float base_y = 1.0f - fill_lvl;
    const float base_amp_px = clamp(sz.y * 0.022f, 1.5f, 7.5f);
    float water_y = base_y;
    float wake_glow = 0.0f;

    if (reduced <= 0.5f) {
        const float xn = uv.x;
        // Integer multiples of kOmega over 8.0s + per-tile phase offset -> seamless & out of sync
        const float h0 = 0.54f * sin(xn * kTau * 1.0f + phase * 2.0f + tile_ph);
        const float h1 = 0.30f * cos(xn * kTau * 2.0f - phase * 3.0f + tile_ph * 1.37f);
        const float h2 = 0.16f * sin(xn * kTau * 3.0f + phase * 5.0f + tile_ph * 2.13f);
        float amp_px = base_amp_px * (1.0f + 0.55f * hover * abs(ptr_vx));
        float disp_px = (h0 + h1 + h2) * amp_px;

        // Cursor-reactive Mexican-hat wake tilted subtly by pointer velocity X
        if (hover > 0.001f) {
            float sigma = max(sz.x * 0.22f, 18.0f);
            float dx = (lp.x - ptr_local.x) / sigma;
            float wake = (1.0f - dx * dx) * exp(-0.5f * dx * dx);
            float skew = (lp.x - ptr_local.x) / sigma * (-ptr_vx * 0.85f) * exp(-0.5f * dx * dx);
            float lift_px = clamp(sz.y * 0.048f, 3.0f, 13.0f);
            disp_px += (wake * (0.55f + 0.65f * abs(ptr_vx)) + skew) * lift_px * hover;
            wake_glow = exp(-dx * dx * 0.9f) * hover * (0.65f + 0.70f * abs(ptr_vx));
        }
        water_y = base_y + disp_px / sz.y;
    }

    const float aa_y = max(1.1f / sz.y, 0.002f);
    const float fluid_mask = smoothstep(water_y - aa_y, water_y + aa_y, uv.y);
    const float above_px = max(water_y - uv.y, 0.0f) * sz.y;
    const float below_px = max(uv.y - water_y, 0.0f) * sz.y;

    // Backlit crimson air-chamber bounce glow just above crest
    float bounce_w = clamp(sz.y * 0.16f, 8.0f, 32.0f);
    float bounce = exp(-above_px / bounce_w);
    chamber += kBloodCurrent * (0.28f * bounce * intensity);
    chamber += kCrestScarlet * ((0.12f + 0.16f * wake_glow) * exp(-above_px / 6.5f) * intensity);

    // Unique per-tile marbled domain-warped blood plasma interior
    const float tile_scale = max(min(sz.x, sz.y) * 0.68f, 42.0f);
    const float2 marble_p = lp / tile_scale + float2(tile_ph * 0.73f, -tile_ph * 0.41f);
    const float2 mv = bld_marbled_blood(marble_p, (reduced > 0.5f) ? 0.0f : (phase + tile_ph));

    const float depth_n = clamp((uv.y - water_y) / max(1.0f - water_y, 0.08f), 0.0f, 1.0f);
    const float subsurface = exp(-below_px / clamp(sz.y * 0.24f, 12.0f, 42.0f));

    float3 blood = mix(kBloodClot, kBloodCurrent, smoothstep(0.05f, 0.88f, mv.x) * (1.0f - 0.32f * depth_n));
    blood += kBloodVein * (mv.y * (0.38f + 0.28f * subsurface) * (1.0f - 0.38f * depth_n));
    blood = mix(blood, kCrestScarlet, clamp(0.42f * subsurface * (0.65f + 0.35f * mv.x), 0.0f, 0.72f));
    blood *= intensity * (1.0f + 0.20f * hover + 0.10f * selected);

    // Glowing backlit scarlet / rose-cream meniscus wave crest (#ff5a52 / #ff9b8e)
    const float lip_w = (reduced > 0.5f) ? 2.2f : (2.6f + 2.4f * wake_glow);
    const float lip_body = exp(-below_px / lip_w);
    const float lip_hot  = exp(-below_px / 1.4f);
    blood = mix(blood, kCrestScarlet, clamp(0.62f * lip_body, 0.0f, 0.82f));
    blood = mix(blood, kCrestHighlight, clamp((0.52f + 0.30f * wake_glow) * lip_hot, 0.0f, 0.94f));

    float3 col = mix(chamber, blood, fluid_mask);
    // Razor backlit crest feather right across the waterline edge
    float crest_line = exp(-abs(uv.y - water_y) * sz.y / 1.9f);
    col += kCrestHighlight * ((0.14f + 0.18f * wake_glow) * crest_line);

    // Curved inner glass wall AO + subtle top-left directional specular sheen
    const float wall_ao_x = 0.68f + 0.32f * smoothstep(0.0f, min(0.20f, 16.0f / sz.x), min(uv.x, 1.0f - uv.x));
    const float wall_ao_y = 0.74f + 0.26f * smoothstep(0.0f, min(0.22f, 16.0f / sz.y), min(uv.y, 1.0f - uv.y));
    col *= wall_ao_x * wall_ao_y;
    col += kBoneSpecular * (0.014f * exp(-(lp.x * lp.x + lp.y * lp.y) / max(sz.x * sz.y * 0.18f, 400.0f)));

    // Dark bottom scrim so white path labels + big New York serif byte sizes read sharply
    const float label_gate = smoothstep(26.0f, 52.0f, sz.y);
    const float bottom_scrim = smoothstep(0.46f, 0.98f, uv.y) * label_gate;
    col = mix(col, kBgObsidian, 0.56f * bottom_scrim);

    // Crisp borders: quiet glass rim -> white-rose hover (1.5px) -> bright white selected (2.0px) / hazard dashed
    const float rim_w = (selected > 0.01f) ? 2.0f : ((hover > 0.01f || is_unsafe > 0.5f) ? 1.5f : 1.0f);
    const float rim_mask = 1.0f - smoothstep(0.0f, rim_w, abs(sd + rim_w * 0.5f));
    float3 rim_col = mix(kBorderSubtle * 0.85f, kBoneSpecular * 0.14f, smoothstep(0.8f, 0.0f, uv.y));

    if (is_unsafe > 0.5f && selected <= 0.01f) {
        // Uniform dashed amber-crimson Zip-Slip hazard rim along all 4 tank edges
        float edge_coord = (abs(lp.y - sz.y * 0.5f) > abs(lp.x - sz.x * 0.5f) * (sz.y / sz.x)) ? lp.x : lp.y;
        float dash = step(0.42f, fract(edge_coord * 0.085f));
        rim_col = mix(kHazardAmber * 0.32f, mix(kHazardAmber, kCrestScarlet, 0.35f), dash);
        col = mix(col, rim_col, rim_mask * (0.78f + 0.18f * hover));
    } else if (selected > 0.01f) {
        col = mix(col, kWhiteRim, rim_mask * clamp(0.92f * selected, 0.0f, 0.96f));
    } else if (hover > 0.01f) {
        float3 hov_rim = mix(kCrestHighlight, kWhiteRim, 0.72f);
        col = mix(col, hov_rim, rim_mask * clamp(0.88f * hover, 0.0f, 0.92f));
    } else {
        col = mix(col, rim_col, rim_mask * 0.80f);
    }

    // Seamless Porter-Duff composite of rounded tank over outer crimson halo
    const float out_a = mask + halo_fall * (1.0f - mask);
    const float3 out_rgb = (col * mask + halo_col * halo_fall * (1.0f - mask)) / max(out_a, 1e-4f);
    return float4(bld_finalize_rgb(out_rgb, in.position.xy), out_a);
}
