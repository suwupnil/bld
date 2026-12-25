// Live WebGL2 Leech Blood-Tank Treemap Shader Overlay (60fps rippling + cursor-reactive wakes)
// Direct GLSL ES 3.00 port of bld_tile_blood_fragment from native/bld_shaders.metal.

const T_VERT = `#version 300 es
precision highp float;
out vec2 v_uv;
void main() {
  vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);
  v_uv = vec2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  gl_Position = vec4(p, 0.0, 1.0);
}
`;

const T_FRAG = `#version 300 es
precision highp float;

in vec2 v_uv;
out vec4 fragColor;

uniform vec2  u_size;         // tile pixel size
uniform float u_time;
uniform float u_fill;         // 0.08..0.95
uniform float u_phase;        // per-tile offset
uniform float u_hover;        // 0..1
uniform float u_selected;     // 0..1
uniform vec2  u_ptr_local;    // cursor in tile px
uniform float u_ptr_vx;       // -1..1
uniform float u_unsafe;       // 0 or 1

const float kTau = 6.28318530718;
const vec3 kBgObsidian     = vec3(0.00273, 0.00212, 0.00243);
const vec3 kHeadspace      = vec3(0.00478, 0.00152, 0.00212);
const vec3 kBloodClot      = vec3(0.03310, 0.00091, 0.00243);
const vec3 kBloodCurrent   = vec3(0.47930, 0.00605, 0.01764);
const vec3 kBloodVein      = vec3(0.85499, 0.02416, 0.04519);
const vec3 kCrestScarlet   = vec3(1.00000, 0.10220, 0.08440);
const vec3 kCrestHighlight = vec3(1.00000, 0.32780, 0.27050);
const vec3 kBorderSubtle   = vec3(0.03950, 0.02520, 0.02730);
const vec3 kBoneSpecular   = vec3(0.90470, 0.82280, 0.77580);
const vec3 kWhiteRim       = vec3(0.94730, 0.89620, 0.86320);
const vec3 kHazardAmber    = vec3(0.95000, 0.25500, 0.06800);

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
  vec2 h00 = hash22(i);
  vec2 h10 = hash22(i + vec2(1.0, 0.0));
  vec2 h01 = hash22(i + vec2(0.0, 1.0));
  vec2 h11 = hash22(i + vec2(1.0, 1.0));
  float a00 = h00.x * kTau + phase * (h00.y > 0.5 ? 1.0 : -1.0);
  float a10 = h10.x * kTau + phase * (h10.y > 0.5 ? 1.0 : -1.0);
  float a01 = h01.x * kTau + phase * (h01.y > 0.5 ? 1.0 : -1.0);
  float a11 = h11.x * kTau + phase * (h11.y > 0.5 ? 1.0 : -1.0);
  return mix(
    mix(dot(vec2(cos(a00), sin(a00)), f), dot(vec2(cos(a10), sin(a10)), f - vec2(1.0, 0.0)), u.x),
    mix(dot(vec2(cos(a01), sin(a01)), f - vec2(0.0, 1.0)), dot(vec2(cos(a11), sin(a11)), f - vec2(1.0, 1.0)), u.x),
    u.y
  );
}

vec2 marbledBlood(vec2 p, float phase) {
  mat2 rot = mat2(0.8, 0.6, -0.6, 0.8);
  vec2 da = vec2(cos(phase), sin(phase)) * 0.28;
  vec2 db = vec2(cos(-phase + 1.7), sin(-phase + 1.7)) * 0.24;
  vec2 q = vec2(gradNoise(p + da, phase), gradNoise(rot * (p * 1.18) + vec2(5.2, -3.7) + db, phase));
  vec2 wp = p * 1.48 + q * 1.22;
  float nb = gradNoise(wp + db * 0.72, phase);
  float nv = gradNoise(rot * (wp * 1.86) + vec2(-2.9, 6.4) + da * 0.60, phase * 2.0);
  return vec2(
    smoothstep(-0.48, 0.54, 0.68 * nb + 0.32 * nv),
    pow(clamp(1.0 - abs(nv * 1.15 + nb * 0.48), 0.0, 1.0), 2.1)
  );
}

float sdBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - (b - vec2(r));
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
  vec2 sz = max(u_size, vec2(1.0));
  vec2 lp = v_uv * sz;
  vec2 uv = v_uv;
  float phase = u_time * 1.15;
  float r = clamp(min(sz.x, sz.y) * 0.06, 4.0, 12.0);
  float sd = sdBox(lp - sz * 0.5, sz * 0.5 - vec2(1.0), r);
  float mask = 1.0 - smoothstep(-0.75, 0.75, sd);
  if (mask <= 0.001) { fragColor = vec4(0.0); return; }

  // Upper smoky obsidian air chamber
  vec3 chamber = mix(kHeadspace, kBgObsidian * 1.15, clamp(uv.y * 0.9, 0.0, 1.0));
  chamber *= 0.80 + 0.20 * smoothstep(0.0, 0.16, uv.y);
  chamber += kBoneSpecular * (0.014 * exp(-lp.y / 2.6));
  if (u_unsafe > 0.5) chamber = mix(chamber, vec3(0.052, 0.008, 0.006), 0.58);

  // Rippling waterline + cursor-reactive Mexican-hat wave wake
  float base_y = 1.0 - clamp(u_fill, 0.06, 0.94);
  float amp_px = clamp(sz.y * 0.025, 2.0, 9.0);
  float h0 = 0.54 * sin(uv.x * kTau * 1.0 + phase * 1.6 + u_phase);
  float h1 = 0.30 * cos(uv.x * kTau * 2.0 - phase * 2.2 + u_phase * 1.37);
  float h2 = 0.16 * sin(uv.x * kTau * 3.0 + phase * 3.1 + u_phase * 2.13);
  float disp_px = (h0 + h1 + h2) * amp_px * (1.0 + 0.6 * u_hover * abs(u_ptr_vx));
  float wake_glow = 0.0;
  if (u_hover > 0.001) {
    float sigma = max(sz.x * 0.22, 24.0);
    float dx = (lp.x - u_ptr_local.x) / sigma;
    float wake = (1.0 - dx * dx) * exp(-0.5 * dx * dx);
    float skew = dx * (-u_ptr_vx * 0.95) * exp(-0.5 * dx * dx);
    float lift = clamp(sz.y * 0.058, 4.0, 18.0);
    disp_px += (wake * (0.65 + 0.75 * abs(u_ptr_vx)) + skew) * lift * u_hover;
    wake_glow = exp(-dx * dx * 0.85) * u_hover * (0.65 + 0.75 * abs(u_ptr_vx));
  }
  float water_y = base_y + disp_px / sz.y;
  float aa_y = max(1.3 / sz.y, 0.002);
  float fluid_mask = smoothstep(water_y - aa_y, water_y + aa_y, uv.y);
  float above_px = max(water_y - uv.y, 0.0) * sz.y;
  float below_px = max(uv.y - water_y, 0.0) * sz.y;

  chamber += kBloodCurrent * (0.30 * exp(-above_px / clamp(sz.y * 0.16, 10.0, 36.0)));
  chamber += kCrestScarlet * ((0.14 + 0.22 * wake_glow) * exp(-above_px / 8.0));

  float tile_scale = max(min(sz.x, sz.y) * 0.66, 48.0);
  vec2 mv = marbledBlood(lp / tile_scale + vec2(u_phase * 0.73, -u_phase * 0.41), phase + u_phase);
  float depth_n = clamp((uv.y - water_y) / max(1.0 - water_y, 0.08), 0.0, 1.0);
  float subsurf = exp(-below_px / clamp(sz.y * 0.24, 14.0, 48.0));

  vec3 blood = mix(kBloodClot, kBloodCurrent, smoothstep(0.05, 0.88, mv.x) * (1.0 - 0.30 * depth_n));
  blood += kBloodVein * (mv.y * (0.42 + 0.30 * subsurf) * (1.0 - 0.35 * depth_n));
  blood = mix(blood, kCrestScarlet, clamp(0.45 * subsurf * (0.65 + 0.35 * mv.x), 0.0, 0.74));
  blood *= (1.0 + 0.22 * u_hover + 0.12 * u_selected);

  float lip_w = 3.0 + 3.0 * wake_glow;
  blood = mix(blood, kCrestScarlet, clamp(0.64 * exp(-below_px / lip_w), 0.0, 0.85));
  blood = mix(blood, kCrestHighlight, clamp((0.55 + 0.32 * wake_glow) * exp(-below_px / 1.6), 0.0, 0.95));

  vec3 col = mix(chamber, blood, fluid_mask);
  col += kCrestHighlight * ((0.18 + 0.22 * wake_glow) * exp(-abs(uv.y - water_y) * sz.y / 2.2));

  // Glass wall AO & bottom scrim for typography
  float wall_ao = (0.68 + 0.32 * smoothstep(0.0, min(0.20, 18.0 / sz.x), min(uv.x, 1.0 - uv.x)))
                * (0.74 + 0.26 * smoothstep(0.0, min(0.22, 18.0 / sz.y), min(uv.y, 1.0 - uv.y)));
  col *= wall_ao;
  float bottom_scrim = smoothstep(0.45, 0.98, uv.y) * smoothstep(26.0, 56.0, sz.y);
  col = mix(col, kBgObsidian, 0.54 * bottom_scrim);

  // Crisp tank borders
  float rim_w = (u_selected > 0.01) ? 2.4 : ((u_hover > 0.01 || u_unsafe > 0.5) ? 1.8 : 1.2);
  float rim_mask = 1.0 - smoothstep(0.0, rim_w, abs(sd + rim_w * 0.5));
  vec3 rim_col = mix(kBorderSubtle * 0.95, kBoneSpecular * 0.16, smoothstep(0.8, 0.0, uv.y));
  if (u_unsafe > 0.5 && u_selected <= 0.01) {
    float ec = (abs(lp.y - sz.y * 0.5) > abs(lp.x - sz.x * 0.5) * (sz.y / sz.x)) ? lp.x : lp.y;
    float dash = step(0.42, fract(ec * 0.08));
    rim_col = mix(kHazardAmber * 0.35, mix(kHazardAmber, kCrestScarlet, 0.35), dash);
    col = mix(col, rim_col, rim_mask * 0.90);
  } else if (u_selected > 0.01) {
    col = mix(col, kWhiteRim, rim_mask * 0.96);
  } else if (u_hover > 0.01) {
    col = mix(col, mix(kCrestHighlight, kWhiteRim, 0.72), rim_mask * 0.90);
  } else {
    col = mix(col, rim_col, rim_mask * 0.85);
  }

  vec3 srgb = linearToSrgb(col) + (ign(gl_FragCoord.xy) - 0.5) / 255.0;
  fragColor = vec4(clamp(srgb, 0.0, 1.0), mask);
}
`;

export function createTreemapRenderer(canvas) {
  const gl = canvas.getContext('webgl2', {
    antialias: false,
    alpha: true,
    premultipliedAlpha: true,
    preserveDrawingBuffer: true,
  });
  if (!gl) throw new Error('WebGL2 unavailable for treemap');

  const compile = (type, src) => {
    const s = gl.createShader(type);
    gl.shaderSource(s, src);
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
    return s;
  };
  const prog = gl.createProgram();
  gl.attachShader(prog, compile(gl.VERTEX_SHADER, T_VERT));
  gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, T_FRAG));
  gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
  gl.useProgram(prog);
  const vao = gl.createVertexArray();
  gl.bindVertexArray(vao);

  const locs = {};
  for (const k of ['u_size', 'u_time', 'u_fill', 'u_phase', 'u_hover', 'u_selected', 'u_ptr_local', 'u_ptr_vx', 'u_unsafe']) {
    locs[k] = gl.getUniformLocation(prog, k);
  }

  gl.enable(gl.BLEND);
  gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

  return {
    renderTiles(tiles, t, ptrX, ptrY, ptrVx, selectedId) {
      const W = canvas.width;
      const H = canvas.height;
      gl.viewport(0, 0, W, H);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.useProgram(prog);
      gl.bindVertexArray(vao);

      for (const tile of tiles) {
        // Flip Y for WebGL viewport origin (bottom-left)
        const vy = H - (tile.y + tile.h);
        gl.viewport(Math.round(tile.x), Math.round(vy), Math.round(tile.w), Math.round(tile.h));
        const hovered = (ptrX >= tile.x && ptrX <= tile.x + tile.w && ptrY >= tile.y && ptrY <= tile.y + tile.h) ? 1.0 : 0.0;
        const selected = tile.id === selectedId ? 1.0 : 0.0;
        gl.uniform2f(locs.u_size, tile.w, tile.h);
        gl.uniform1f(locs.u_time, t);
        gl.uniform1f(locs.u_fill, tile.fill);
        gl.uniform1f(locs.u_phase, tile.phase);
        gl.uniform1f(locs.u_hover, hovered);
        gl.uniform1f(locs.u_selected, selected);
        gl.uniform2f(locs.u_ptr_local, ptrX - tile.x, ptrY - tile.y);
        gl.uniform1f(locs.u_ptr_vx, ptrVx);
        gl.uniform1f(locs.u_unsafe, tile.unsafe ? 1.0 : 0.0);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
      gl.finish();
    },
  };
}
