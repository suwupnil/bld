// WebGL2 GLSL ES 3.00 port of native/bld_shaders.metal + cinematic launch-film shader modes.
// Modes:
//   0 = Obsidian crimson-silk backdrop with drifting caustics & spotlight breath
//   1 = Rising blood-fluid tank (progress 0..1) with backlit scarlet meniscus & rising micro-bubbles
//   2 = Full-frame marbled crimson celebration glass with central bone-legibility vignette
//   3 = High-energy marbled blood-silk vortex (for hero hook, CTA & transition smash)
// Includes subtle chromatic aberration micro-hits on beat impacts, CRT/film grain, and IGN dithering.

export const VERT_SRC = `#version 300 es
precision highp float;
out vec2 v_uv;
void main() {
  vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);
  v_uv = vec2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  gl_Position = vec4(p, 0.0, 1.0);
}
`;

export const FRAG_SRC = `#version 300 es
precision highp float;

in vec2 v_uv;
out vec4 fragColor;

uniform vec2  u_resolution;
uniform vec2  u_pointer;      // normalized 0..1 top-left
uniform float u_pointer_vx;   // -1..1
uniform float u_time;         // seconds (continuous)
uniform float u_fluid_level;  // 0..1 rising blood level
uniform float u_velocity;     // 0..1 fluid stir intensity
uniform float u_mode;         // 0=backdrop, 1=rising, 2=celebrate, 3=vortex
uniform float u_mode_mix;     // optional crossfade blend
uniform float u_aberration;   // 0..1 chromatic aberration micro-hit
uniform float u_flash;        // 0..1 crimson/bone impact flash
uniform float u_grain;        // 0..1 film grain amplitude
uniform float u_vignette;     // 0..1 vignette strength
uniform float u_darkness;     // 0..1 dim for text readability

const float kTau = 6.28318530718;

// Exact bld linear sRGB tokens from native/bld_shaders.metal
const vec3 kBgObsidian     = vec3(0.00273, 0.00212, 0.00243);
const vec3 kSpotCrimson    = vec3(0.20500, 0.00300, 0.01030);
const vec3 kAccentPrimary  = vec3(0.68670, 0.00750, 0.02620);
const vec3 kAccentDeep     = vec3(0.06850, 0.00120, 0.00520);
const vec3 kLobeWarm       = vec3(0.02200, 0.00190, 0.00380);
const vec3 kHeadspace      = vec3(0.00478, 0.00152, 0.00212);
const vec3 kBloodClot      = vec3(0.03310, 0.00091, 0.00243);
const vec3 kBloodCurrent   = vec3(0.47930, 0.00605, 0.01764);
const vec3 kBloodVein      = vec3(0.85499, 0.02416, 0.04519);
const vec3 kFluidDeep      = vec3(0.01300, 0.00091, 0.00243);
const vec3 kCrestScarlet   = vec3(1.00000, 0.10220, 0.08440);
const vec3 kCrestHighlight = vec3(1.00000, 0.32780, 0.27050);
const vec3 kBoneSpecular   = vec3(0.90470, 0.82280, 0.77580);

vec3 linearToSrgb(vec3 c) {
  c = clamp(c, 0.0, 1.0);
  vec3 lo = c * 12.92;
  vec3 hi = 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(hi, lo, step(c, vec3(0.0031308)));
}

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec2 hash22(vec2 ip) {
  vec2 q = fract(ip * vec2(0.1031, 0.1030));
  q += dot(q, q.yx + 33.33);
  return fract((q.xx + q.yx) * q.xy);
}

float gradNoise(vec2 p, float phase) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

  vec2 h00 = hash22(i + vec2(0.0, 0.0));
  vec2 h10 = hash22(i + vec2(1.0, 0.0));
  vec2 h01 = hash22(i + vec2(0.0, 1.0));
  vec2 h11 = hash22(i + vec2(1.0, 1.0));

  float a00 = h00.x * kTau + phase * (h00.y > 0.5 ? 1.0 : -1.0);
  float a10 = h10.x * kTau + phase * (h10.y > 0.5 ? 1.0 : -1.0);
  float a01 = h01.x * kTau + phase * (h01.y > 0.5 ? 1.0 : -1.0);
  float a11 = h11.x * kTau + phase * (h11.y > 0.5 ? 1.0 : -1.0);

  float g00 = dot(vec2(cos(a00), sin(a00)), f - vec2(0.0, 0.0));
  float g10 = dot(vec2(cos(a10), sin(a10)), f - vec2(1.0, 0.0));
  float g01 = dot(vec2(cos(a01), sin(a01)), f - vec2(0.0, 1.0));
  float g11 = dot(vec2(cos(a11), sin(a11)), f - vec2(1.0, 1.0));

  return mix(mix(g00, g10, u.x), mix(g01, g11, u.x), u.y);
}

float caustics(vec2 p, float phase) {
  mat2 rot = mat2(0.8, 0.6, -0.6, 0.8);
  vec2 d1 = vec2(cos(phase), sin(phase)) * 0.24;
  vec2 d2 = vec2(cos(-phase + 1.3), sin(-phase + 1.3)) * 0.18;
  float n1 = gradNoise(p + d1, phase);
  float n2 = gradNoise(rot * (p * 1.93) + vec2(7.3, -4.1) + d2, phase * 2.0);
  return 0.62 * n1 + 0.38 * n2;
}

vec2 marbledBlood(vec2 p, float phase) {
  mat2 rot = mat2(0.8, 0.6, -0.6, 0.8);
  vec2 da = vec2(cos(phase), sin(phase)) * 0.30;
  vec2 db = vec2(cos(-phase + 1.7), sin(-phase + 1.7)) * 0.26;
  float qx = gradNoise(p + da, phase);
  float qy = gradNoise(rot * (p * 1.18) + vec2(5.2, -3.7) + db, phase);
  vec2 q = vec2(qx, qy);

  vec2 wp = p * 1.48 + q * 1.28;
  float n_body = gradNoise(wp + db * 0.72, phase);
  float n_vein = gradNoise(rot * (wp * 1.86) + vec2(-2.9, 6.4) + da * 0.60, phase * 2.0);

  float plasma = smoothstep(-0.48, 0.54, 0.68 * n_body + 0.32 * n_vein);
  float vein   = pow(clamp(1.0 - abs(n_vein * 1.15 + n_body * 0.48), 0.0, 1.0), 2.1);
  return vec2(plasma, vein);
}

vec3 evalScene(vec2 uv, float phase, float mode) {
  vec2 vp = max(u_resolution, vec2(1.0));
  float aspect = vp.x / vp.y;
  vec3 col = kBgObsidian;

  if (mode < 0.5) {
    // Mode 0: Obsidian crimson-glass studio backdrop with caustic wisps & top spotlight
    vec2 center = vec2(0.5 + 0.07 * sin(phase * 0.5), 0.06 + 0.03 * cos(phase * 0.7));
    vec2 d_spot = (uv - center) * vec2(aspect * 0.78, 1.25);
    float spot_wide = exp(-dot(d_spot, d_spot) / 0.48);
    float spot_core = exp(-dot(d_spot, d_spot) / 0.17);

    vec2 lobe_c = vec2(0.18 + 0.08 * cos(phase * 0.55), 0.78 + 0.06 * sin(phase * 0.45));
    float lobe = exp(-dot((uv - lobe_c) * vec2(aspect * 0.7, 1.0), (uv - lobe_c) * vec2(aspect * 0.7, 1.0)) / 0.38);

    vec2 lobe2_c = vec2(0.84 + 0.06 * sin(phase * 0.4), 0.68 + 0.07 * cos(phase * 0.5));
    float lobe2 = exp(-dot((uv - lobe2_c) * vec2(aspect * 0.75, 1.0), (uv - lobe2_c) * vec2(aspect * 0.75, 1.0)) / 0.36);

    float c_raw = caustics(uv * vec2(aspect * 1.4, 1.4) + vec2(0.0, u_time * 0.04), phase * 0.6);
    float c_wisp = pow(clamp(0.52 + 0.85 * c_raw, 0.0, 1.0), 2.1);

    // Faint marbled under-silk glowing inside the obsidian
    vec2 mv = marbledBlood((uv - 0.5) * vec2(aspect, 1.0) * 1.8, phase * 0.45);
    col += kBloodClot * (0.55 * mv.x);
    col += kBloodVein * (0.045 * mv.y * (0.35 + 0.65 * spot_wide));
    col += kSpotCrimson * (spot_wide * 0.92 * mix(0.75, 1.35, c_wisp));
    col += kAccentPrimary * (spot_core * 0.24);
    col += kAccentDeep * (lobe * 0.85 + lobe2 * 0.65);
    col += kLobeWarm * (0.45 * c_wisp * (lobe + spot_wide * 0.4));

    // Top specular glass horizon
    col += kCrestHighlight * (0.045 * exp(-(uv.y * vp.y) / 3.5) * spot_wide);
  } else if (mode < 1.5) {
    // Mode 1: Full-frame rising Leech marbled blood tank with backlit scarlet meniscus crest
    float fill_p = clamp(u_fluid_level, 0.0, 1.0);
    float vel = clamp(u_velocity, 0.0, 1.0);
    float base_y = 1.0 - fill_p;

    float h0 = 0.52 * sin(uv.x * kTau * 1.4 + phase * 1.5);
    float h1 = 0.30 * cos(uv.x * kTau * 2.6 - phase * 2.1 + 0.9);
    float h2 = 0.18 * sin(uv.x * kTau * 4.2 + phase * 3.0 + 2.1);
    float amp = mix(0.010, 0.032, vel) * smoothstep(0.0, 0.08, fill_p) * smoothstep(1.0, 0.94, fill_p);
    float disp = (h0 + h1 + h2) * amp;

    // Cursor-reactive Mexican-hat wave wake
    float dx = (uv.x - u_pointer.x) / 0.14;
    float wake = (1.0 - dx * dx) * exp(-0.5 * dx * dx);
    float skew = dx * (-u_pointer_vx * 0.8) * exp(-0.5 * dx * dx);
    float wake_glow = exp(-dx * dx * 0.85) * (0.35 + 0.65 * vel);
    disp += (wake * 0.018 + skew * 0.015) * vel;

    float water_y = base_y + disp;
    float aa = 2.0 / vp.y;
    float fluid_mask = smoothstep(water_y - aa, water_y + aa, uv.y);
    float above_px = max(water_y - uv.y, 0.0) * vp.y;
    float below_px = max(uv.y - water_y, 0.0) * vp.y;

    // Obsidian chamber above meniscus with drifting caustic air bounce
    vec2 mv_bg = marbledBlood(uv * vec2(aspect * 1.3, 1.3), phase * 0.35);
    vec3 chamber = mix(kHeadspace, kBgObsidian * 1.3, clamp(uv.y * 0.7, 0.0, 1.0));
    chamber += kBloodCurrent * (0.32 * exp(-above_px / 95.0));
    chamber += kCrestScarlet * ((0.18 + 0.22 * wake_glow) * exp(-above_px / 18.0));
    chamber += kAccentDeep * (0.28 * mv_bg.x * exp(-above_px / 220.0));

    // Marbled viscous blood plasma interior
    vec2 mp = (uv - vec2(0.0, water_y * 0.35)) * vec2(aspect * 1.85, 1.85);
    vec2 mv = marbledBlood(mp, phase * 0.65);
    float depth_n = clamp((uv.y - water_y) / max(1.0 - water_y, 0.08), 0.0, 1.0);
    float subsurf = exp(-below_px / 110.0);

    vec3 fluid = mix(kBloodClot, kBloodCurrent, smoothstep(0.05, 0.88, mv.x) * (1.0 - 0.32 * depth_n));
    fluid = mix(fluid, kFluidDeep, depth_n * 0.42 * (1.0 - 0.35 * mv.x));
    fluid += kBloodVein * (mv.y * (0.48 + 0.32 * subsurf) * (1.0 - 0.30 * depth_n));
    fluid = mix(fluid, kCrestScarlet, clamp(0.46 * subsurf * (0.65 + 0.35 * mv.x), 0.0, 0.74));

    // Velocity-gated rising micro-bubbles inside blood body
    float b_glow = 0.0;
    for (int bi = 0; bi < 14; ++bi) {
      float fi = float(bi);
      float sx = fract(0.08 + fi * 0.173);
      float bx = clamp(sx + 0.025 * sin(phase * 0.8 + fi * 1.9), 0.04, 0.96);
      float mult = 0.16 + 0.08 * float(bi % 3);
      float by_rel = fract(-u_time * mult + fi * 0.273);
      float by = mix(water_y + 0.03, 0.99, by_rel);
      vec2 bd = (uv - vec2(bx, by)) * vp;
      float br = 3.0 + 2.5 * float(bi % 4);
      float r2 = dot(bd, bd) / (br * br);
      float ring = exp(-pow(sqrt(r2) - 0.74, 2.0) / 0.18) * 0.65 + exp(-r2 * 1.2) * 0.35;
      b_glow += ring * smoothstep(water_y, water_y + 0.05, by);
    }
    fluid += kCrestHighlight * (0.065 * b_glow * (0.35 + 0.65 * vel));

    // Backlit scarlet + translucent rose-cream meniscus lip
    float lip_outer = exp(-below_px / (9.0 + 7.0 * vel + 4.0 * wake_glow));
    float lip_core  = exp(-below_px / 3.2);
    fluid = mix(fluid, kCrestScarlet, clamp(0.62 * lip_outer, 0.0, 0.82));
    fluid = mix(fluid, kCrestHighlight, clamp((0.55 + 0.28 * wake_glow) * lip_core, 0.0, 0.92));

    col = mix(chamber, fluid, fluid_mask);
    float crest_glow = exp(-abs(uv.y - water_y) * vp.y / 4.2);
    col += kCrestHighlight * ((0.22 + 0.18 * wake_glow) * crest_glow);
  } else if (mode < 2.5) {
    // Mode 2: Full-frame Leech marbled blood celebration glass
    float v_grad = smoothstep(1.0, 0.0, uv.y);
    vec2 sc = (uv - 0.5) * vec2(aspect, 1.0);
    float r2 = dot(sc, sc);
    float ang = 0.38 * sin(phase * 0.55) * exp(-r2 * 1.15);
    mat2 sw = mat2(cos(ang), sin(ang), -sin(ang), cos(ang));
    vec2 mv = marbledBlood(sw * sc * 2.1, phase * 0.55);

    vec3 fluid = mix(kBloodClot, kBloodCurrent, smoothstep(0.06, 0.88, mv.x) * (0.58 + 0.42 * v_grad));
    fluid = mix(fluid, kFluidDeep, (1.0 - v_grad) * 0.44 * (1.0 - 0.35 * mv.x));
    fluid += kBloodVein * (mv.y * (0.36 + 0.28 * v_grad));
    fluid += kCrestScarlet * (0.18 * mv.x * smoothstep(0.62, 1.0, v_grad));

    // Curved glass wall AO & specular top bevel
    float wall_x = min(uv.x, 1.0 - uv.x);
    fluid *= (0.64 + 0.36 * smoothstep(0.0, 0.14, wall_x)) * (0.72 + 0.28 * smoothstep(0.0, 0.20, 1.0 - uv.y));
    fluid += kCrestHighlight * (0.16 * exp(-(uv.y * vp.y) / 3.8));

    // Dark center oval vignette so big bone-white New York serif stats pop sharply
    vec2 vc = (uv - vec2(0.5, 0.49)) * vec2(aspect * 0.72, 1.08);
    float cvig = exp(-dot(vc, vc) / 0.28);
    col = mix(fluid, kBgObsidian, 0.58 * cvig);
  } else {
    // Mode 3: Kinetic marbled blood-silk vortex (Hero Hook / CTA / Smash Energy)
    vec2 sc = (uv - 0.5) * vec2(aspect, 1.0);
    float r = length(sc);
    float swirl = 1.65 * exp(-r * 1.45) * (0.65 + 0.35 * sin(phase * 0.35));
    mat2 rot = mat2(cos(swirl), sin(swirl), -sin(swirl), cos(swirl));
    vec2 p = rot * sc * 2.35;

    // Cursor wake distortion
    vec2 dp = (uv - u_pointer) * vec2(aspect, 1.0);
    float pd = length(dp);
    p += normalize(dp + vec2(1e-4)) * (0.12 * exp(-pd * 4.2) * (0.4 + 0.6 * u_velocity));

    vec2 mv = marbledBlood(p, phase * 0.65);
    vec2 mv2 = marbledBlood(p * 1.7 + vec2(3.1, -2.4), -phase * 0.45);

    float core_heat = exp(-r * r / 0.26);
    vec3 silk = mix(kBgObsidian * 1.05, kBloodClot, smoothstep(0.05, 0.72, mv.x));
    silk = mix(silk, kBloodCurrent, smoothstep(0.22, 0.94, mv.x * 0.72 + mv2.x * 0.28) * (0.36 + 0.54 * core_heat));
    silk += kBloodVein * (mv.y * (0.52 * core_heat + 0.16) + mv2.y * 0.16);
    silk += kCrestScarlet * (0.24 * pow(mv.y, 1.7) * core_heat);

    // Subtle concentric obsidian ring ripple
    float ring = exp(-pow((r - 0.38 - 0.06 * sin(phase * 0.5)) * 6.5, 2.0));
    silk += kCrestHighlight * (0.048 * ring * mv.x);

    // Obsidian center breathing halo so monumental bone+crimson typography pops razor sharp
    vec2 tc = (uv - 0.5) * vec2(aspect * 0.78, 1.15);
    float center_pocket = exp(-dot(tc, tc) / 0.22);
    col = mix(silk, kBgObsidian * 0.85, 0.62 * center_pocket);
  }

  return col;
}

void main() {
  vec2 uv = v_uv;
  float phase = u_time * 0.78539816; // kTau / 8.0

  // Subtle chromatic aberration micro-hit on beat impacts (radial from center)
  vec2 ca_dir = (uv - 0.5) * (u_aberration * 0.014);
  vec3 col;
  if (u_aberration > 0.004) {
    float r = evalScene(clamp(uv + ca_dir, 0.0, 1.0), phase, u_mode).r;
    vec3 m = evalScene(uv, phase, u_mode);
    float b = evalScene(clamp(uv - ca_dir, 0.0, 1.0), phase, u_mode).b;
    col = vec3(r, m.g, b);
  } else {
    col = evalScene(uv, phase, u_mode);
  }

  // Optional beat impact flash (crimson-bone)
  col += mix(kCrestScarlet, kBoneSpecular, 0.45) * (u_flash * 0.38);

  // Darkness control for crisp typography scenes
  col *= mix(1.0, 0.34, clamp(u_darkness, 0.0, 1.0));

  // Subtle dark obsidian vignette
  vec2 vp = max(u_resolution, vec2(1.0));
  vec2 vc = (uv - 0.5) * vec2(1.12, 1.0);
  float vig = smoothstep(0.36, 1.08, length(vc));
  col = mix(col, kBgObsidian * 0.55, vig * u_vignette);

  // Convert linear -> sRGB
  vec3 srgb = linearToSrgb(col);

  // Subtle cinematic scanline breath + animated film grain (reseeded on 30Hz twos)
  float scan = 1.0 - 0.028 * u_grain * (0.5 + 0.5 * sin(uv.y * vp.y * 1.5708));
  srgb *= scan;
  float frame_seed = floor(u_time * 30.0);
  float gr = ign(gl_FragCoord.xy + vec2(frame_seed * 17.3, frame_seed * 9.7)) - 0.5;
  srgb += gr * (u_grain * 0.048);

  // Always apply 0.5 LSB IGN dither to prevent dark obsidian 8-bit banding
  srgb += (ign(gl_FragCoord.xy) - 0.5) / 255.0;
  fragColor = vec4(clamp(srgb, 0.0, 1.0), 1.0);
}
`;

export function createBloodShader(canvas) {
  const gl = canvas.getContext('webgl2', {
    antialias: false,
    alpha: false,
    depth: false,
    stencil: false,
    preserveDrawingBuffer: true,
    powerPreference: 'high-performance',
  });
  if (!gl) throw new Error('WebGL2 not available');

  const compile = (type, src) => {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
      throw new Error('Shader compile failed: ' + gl.getShaderInfoLog(s));
    }
    return s;
  };

  const prog = gl.createProgram();
  gl.attachShader(prog, compile(gl.VERTEX_SHADER, VERT_SRC));
  gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, FRAG_SRC));
  gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
    throw new Error('Program link failed: ' + gl.getProgramInfoLog(prog));
  }

  gl.useProgram(prog);
  const vao = gl.createVertexArray();
  gl.bindVertexArray(vao);

  const locs = {};
  for (const name of [
    'u_resolution', 'u_pointer', 'u_pointer_vx', 'u_time',
    'u_fluid_level', 'u_velocity', 'u_mode', 'u_mode_mix',
    'u_aberration', 'u_flash', 'u_grain', 'u_vignette', 'u_darkness',
  ]) {
    locs[name] = gl.getUniformLocation(prog, name);
  }

  const dbg = gl.getExtension('WEBGL_debug_renderer_info');
  const glInfo = dbg ? `${gl.getParameter(dbg.UNMASKED_RENDERER_WEBGL)}` : gl.getParameter(gl.RENDERER);

  return {
    glInfo,
    draw(u) {
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.useProgram(prog);
      gl.bindVertexArray(vao);
      gl.uniform2f(locs.u_resolution, canvas.width, canvas.height);
      gl.uniform2f(locs.u_pointer, u.pointerX ?? 0.5, u.pointerY ?? 0.5);
      gl.uniform1f(locs.u_pointer_vx, u.pointerVx ?? 0.0);
      gl.uniform1f(locs.u_time, u.time ?? 0.0);
      gl.uniform1f(locs.u_fluid_level, u.fluidLevel ?? 0.0);
      gl.uniform1f(locs.u_velocity, u.velocity ?? 0.4);
      gl.uniform1f(locs.u_mode, u.mode ?? 0.0);
      gl.uniform1f(locs.u_mode_mix, u.modeMix ?? 0.0);
      gl.uniform1f(locs.u_aberration, u.aberration ?? 0.0);
      gl.uniform1f(locs.u_flash, u.flash ?? 0.0);
      gl.uniform1f(locs.u_grain, u.grain ?? 0.75);
      gl.uniform1f(locs.u_vignette, u.vignette ?? 0.55);
      gl.uniform1f(locs.u_darkness, u.darkness ?? 0.0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      gl.finish();
    },
  };
}
