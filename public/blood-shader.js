/* blood-shader.js — WebGL2 marbled blood-silk hero shader ported from native/bld_shaders.metal.
 * Domain-warped periodic fBm, backlit scarlet meniscus crest, cursor-reactive wave wake,
 * and linear->sRGB IGN dithering so #090708 obsidian stays completely band-free.
 * Gracefully degrades to a CSS crimson silk fallback on no-WebGL2 or prefers-reduced-motion.
 */
(() => {
  'use strict';

  const VERT_SRC = `#version 300 es
precision highp float;
out vec2 vUv;
void main() {
  vec2 pos;
  if (gl_VertexID == 0)      pos = vec2(-1.0, -1.0);
  else if (gl_VertexID == 1) pos = vec2( 3.0, -1.0);
  else                       pos = vec2(-1.0,  3.0);
  vUv = vec2((pos.x + 1.0) * 0.5, 1.0 - (pos.y + 1.0) * 0.5);
  gl_Position = vec4(pos, 0.0, 1.0);
}`;

  const FRAG_SRC = `#version 300 es
precision highp float;

in vec2 vUv;
out vec4 fragColor;

uniform vec2  uResolution;
uniform vec2  uPointer;
uniform vec2  uPointerVel;
uniform float uTime;
uniform float uScroll;
uniform float uHover;

const float kTau         = 6.28318530718;
const float kLoopSeconds = 16.0;
const float kOmega       = kTau / kLoopSeconds;

// Linear sRGB tokens mirrored from native/bld_shaders.metal
const vec3 kBgObsidian     = vec3(0.00273, 0.00212, 0.00243); // #090708
const vec3 kHeadspace      = vec3(0.00478, 0.00152, 0.00212); // #0f0507
const vec3 kAccentDeep     = vec3(0.06850, 0.00120, 0.00520); // #4a0410
const vec3 kSpotCrimson    = vec3(0.20500, 0.00300, 0.01030); // #7d0a1a
const vec3 kBloodClot      = vec3(0.03310, 0.00091, 0.00243); // #330308
const vec3 kBloodCurrent   = vec3(0.47930, 0.00605, 0.01764); // #b81224
const vec3 kBloodVein      = vec3(0.85499, 0.02416, 0.04519); // #ee2b3c
const vec3 kCrestScarlet   = vec3(1.00000, 0.10220, 0.08440); // #ff5a52
const vec3 kCrestHighlight = vec3(1.00000, 0.32780, 0.27050); // #ff9b8e
const vec3 kBoneSpecular   = vec3(0.90470, 0.82280, 0.77580); // #f4eae4

vec3 linearToSrgb(vec3 c) {
  c = clamp(c, 0.0, 1.0);
  vec3 lo = c * 12.92;
  vec3 hi = 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
  return mix(hi, lo, step(c, vec3(0.0031308)));
}

float ign(vec2 px) {
  return fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));
}

vec2 hash22(vec2 ip) {
  vec2 q = fract(ip * vec2(0.1031, 0.1030));
  q += dot(q, q.yx + 33.33);
  return fract((q.xx + q.yx) * q.xy);
}

float gradNoisePeriodic(vec2 p, float phase) {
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

vec2 marbledBlood(vec2 p, float phase) {
  const mat2 rot = mat2(0.8, 0.6, -0.6, 0.8);
  vec2 driftA = vec2(cos(phase), sin(phase)) * 0.30;
  vec2 driftB = vec2(cos(-phase + 1.7), sin(-phase + 1.7)) * 0.25;
  float qx = gradNoisePeriodic(p + driftA, phase);
  float qy = gradNoisePeriodic(rot * (p * 1.18) + vec2(5.2, -3.7) + driftB, phase);
  vec2 wp = p * 1.42 + vec2(qx, qy) * 1.24;
  float nBody = gradNoisePeriodic(wp + driftB * 0.72, phase);
  float nVein = gradNoisePeriodic(rot * (wp * 1.84) + vec2(-2.9, 6.4) + driftA * 0.58, phase * 2.0);
  float plasma = smoothstep(-0.46, 0.56, 0.68 * nBody + 0.32 * nVein);
  float vein   = pow(clamp(1.0 - abs(nVein * 1.12 + nBody * 0.46), 0.0, 1.0), 2.2);
  return vec2(plasma, vein);
}

void main() {
  vec2 vp = max(uResolution, vec2(1.0));
  vec2 uv = clamp(vUv, 0.0, 1.0);
  float aspect = vp.x / vp.y;
  float phase = uTime * kOmega;
  float ptrSpeed = clamp(length(uPointerVel) * 3.0, 0.0, 1.0);

  // Subtle volumetric obsidian spotlight above the wordmark
  vec3 col = kBgObsidian;
  float breath = 1.0 + 0.06 * sin(phase);
  vec2 spotC = vec2(0.50 + 0.04 * sin(phase), 0.14 + 0.02 * cos(phase));
  vec2 dSpot = (uv - spotC) * vec2(aspect * 0.52, 1.55);
  float spotWide = exp(-dot(dSpot, dSpot) / 0.48);
  vec2 dCore = (uv - spotC) * vec2(aspect * 0.72, 1.85);
  float spotCore = exp(-dot(dCore, dCore) / 0.18);

  // Domain-warped marbled blood-silk drifting gently behind the hero
  vec2 pOffset = (uPointer - vec2(0.5)) * (0.14 * uHover);
  vec2 marbleUv = vec2((uv.x - 0.5) * aspect * 1.35, (uv.y - 0.38) * 1.55) - pOffset;
  vec2 mv = marbledBlood(marbleUv + vec2(0.0, uScroll * 0.25), phase);

  // Asymmetric deep wine silk folds in upper/side atmosphere
  float silkMask = smoothstep(0.08, 0.92, mv.x);
  vec3 silkCol = mix(kBgObsidian, kBloodClot * 1.45, silkMask);
  silkCol += kBloodCurrent * (mv.y * 0.28 * (0.35 + 0.65 * spotWide));
  silkCol += kAccentDeep * (0.34 * spotWide * breath * (0.72 + 0.52 * mv.x));
  silkCol += kSpotCrimson * (0.11 * spotCore * breath);
  col = mix(col, silkCol, 0.92);

  // Cursor-reactive crimson wake ripple through the silk
  vec2 pd = (uv - uPointer) * vec2(aspect, 1.0);
  float pDist = length(pd);
  float ripple = sin(pDist * 26.0 - uTime * 3.8) * exp(-pDist * 4.8) * (0.35 + 0.65 * ptrSpeed) * uHover;
  float halo = exp(-pDist / 0.22) * uHover;
  col += kBloodCurrent * (halo * (0.28 + 0.22 * ptrSpeed));
  col += kCrestScarlet * (max(ripple, 0.0) * 0.14 + halo * halo * 0.08);

  // Rising blood-liquid meniscus horizon sweeping across the lower third of the hero
  float baseY = mix(0.84, 0.66, clamp(uScroll, 0.0, 1.0));
  float xc = uv.x - 0.5;
  float h0 = 0.50 * sin(uv.x * kTau * 1.0 + phase * 2.0);
  float h1 = 0.30 * cos(uv.x * kTau * 2.0 - phase * 3.0 + 0.9);
  float h2 = 0.20 * sin(uv.x * kTau * 3.0 + phase * 5.0 + 1.8);
  float px = (uv.x - uPointer.x) / 0.13;
  float ptrNearY = exp(-pow((uPointer.y - baseY) / 0.34, 2.0)) * uHover;
  float wake = (1.0 - px * px) * exp(-0.5 * px * px) * (12.0 + 16.0 * ptrSpeed) * ptrNearY;
  float skew = px * (-uPointerVel.x * 26.0) * exp(-0.5 * px * px) * ptrNearY;
  float waterY = baseY + ((h0 + h1 + h2) * (10.0 + 8.0 * ptrSpeed) - wake + skew + (1.0 - 4.0 * xc * xc) * -8.0) / vp.y;

  float aaY = max(1.25 / vp.y, 0.0015);
  float fluidMask = smoothstep(waterY - aaY, waterY + aaY, uv.y);
  float abovePx = max(waterY - uv.y, 0.0) * vp.y;
  float belowPx = max(uv.y - waterY, 0.0) * vp.y;

  // Air-chamber backlit bounce glow above the meniscus
  col += kBloodCurrent * (0.24 * exp(-abovePx / 42.0));
  col += kCrestScarlet * (0.09 * exp(-abovePx / 12.0) * (1.0 + 0.8 * exp(-px * px) * ptrNearY));

  // Sub-meniscus deep marbled plasma pool settling cleanly into #090708 page ground
  vec2 poolP = vec2(uv.x * aspect * 1.9, (uv.y - waterY) * 2.2) - pOffset * 0.6;
  vec2 poolMv = marbledBlood(poolP, phase + 1.1);
  float depthN = clamp((uv.y - waterY) / max(1.0 - waterY, 0.08), 0.0, 1.0);
  float subsurface = exp(-belowPx / 54.0);
  vec3 fluid = mix(kBloodClot, kBloodCurrent, smoothstep(0.06, 0.86, poolMv.x) * (1.0 - 0.55 * depthN));
  fluid += kBloodVein * (poolMv.y * (0.34 + 0.25 * subsurface) * (1.0 - 0.55 * depthN));
  fluid = mix(fluid, kCrestScarlet, clamp(0.46 * subsurface * (0.65 + 0.35 * poolMv.x), 0.0, 0.72));

  // Backlit scarlet + rose-cream meniscus crest
  float wakeGlow = exp(-px * px * 0.85) * ptrNearY;
  float lipOuter = exp(-belowPx / (4.4 + 2.8 * wakeGlow));
  float lipCore  = exp(-belowPx / 1.9);
  fluid = mix(fluid, kCrestScarlet, clamp(0.58 * lipOuter, 0.0, 0.78));
  fluid = mix(fluid, kCrestHighlight, clamp((0.52 + 0.28 * wakeGlow) * lipCore, 0.0, 0.90));

  // Smooth fade into obsidian page canvas at very bottom edge
  float bottomFade = smoothstep(0.76, 1.0, uv.y);
  fluid = mix(fluid, kBgObsidian, bottomFade * 0.96);

  col = mix(col, fluid, fluidMask);
  float crestLine = exp(-abs(uv.y - waterY) * vp.y / 2.4);
  col += kCrestHighlight * ((0.18 + 0.16 * wakeGlow) * crestLine);

  // Subtle central dark scrim behind hero typography so contrast stays rock-solid
  vec2 textV = (uv - vec2(0.5, 0.42)) * vec2(aspect * 0.72, 1.05);
  float textScrim = exp(-dot(textV, textV) / 0.26);
  col = mix(col, kHeadspace, 0.24 * textScrim);

  // Top hairline sheen & outer vignette
  col += kBoneSpecular * (0.008 * exp(-(uv.y * vp.y) / 2.2));
  vec2 vig = (uv - vec2(0.5, 0.44)) * vec2(1.08, 1.2);
  col = mix(col, kBgObsidian, smoothstep(0.46, 1.26, length(vig)) * 0.62);

  // +/-0.5 LSB IGN dithering in sRGB space removes dark gradient banding
  float dither = (ign(gl_FragCoord.xy) - 0.5) * (1.0 / 255.0);
  vec3 srgb = clamp(linearToSrgb(col) + dither, 0.0, 1.0);
  fragColor = vec4(srgb, 1.0);
}`;

  function createShader(gl, type, src) {
    const sh = gl.createShader(type);
    if (!sh) return null;
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  function initBloodHeroShader() {
    const canvas = document.getElementById('hero-shader');
    const hero = document.getElementById('top');
    if (!canvas || !hero) return;

    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (reducedMotion) {
      hero.classList.add('shader-fallback');
      return;
    }

    let gl = null;
    try {
      gl = canvas.getContext('webgl2', {
        alpha: false,
        antialias: false,
        depth: false,
        stencil: false,
        powerPreference: 'default',
        preserveDrawingBuffer: false,
      });
    } catch (_) {
      gl = null;
    }

    if (!gl) {
      hero.classList.add('shader-fallback');
      return;
    }

    const vs = createShader(gl, gl.VERTEX_SHADER, VERT_SRC);
    const fs = createShader(gl, gl.FRAGMENT_SHADER, FRAG_SRC);
    if (!vs || !fs) {
      hero.classList.add('shader-fallback');
      return;
    }

    const prog = gl.createProgram();
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.linkProgram(prog);
    gl.deleteShader(vs);
    gl.deleteShader(fs);

    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
      gl.deleteProgram(prog);
      hero.classList.add('shader-fallback');
      return;
    }

    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    gl.useProgram(prog);

    const uRes = gl.getUniformLocation(prog, 'uResolution');
    const uPtr = gl.getUniformLocation(prog, 'uPointer');
    const uVel = gl.getUniformLocation(prog, 'uPointerVel');
    const uTime = gl.getUniformLocation(prog, 'uTime');
    const uScroll = gl.getUniformLocation(prog, 'uScroll');
    const uHover = gl.getUniformLocation(prog, 'uHover');

    let targetPtr = { x: 0.52, y: 0.72 };
    let smoothPtr = { x: 0.52, y: 0.72 };
    let ptrVel = { x: 0, y: 0 };
    let targetHover = 0.25;
    let smoothHover = 0.25;
    let inView = true;
    let rafId = 0;
    let lastTs = performance.now();
    let elapsed = 2.6; // non-zero rich silk phase on frame 0

    function resize() {
      const rect = hero.getBoundingClientRect();
      // Cap shader render scale at 1.25x for silky 60fps on 5K/Retina displays
      const dpr = Math.min(window.devicePixelRatio || 1, 1.25);
      const w = Math.max(1, Math.round(rect.width * dpr));
      const h = Math.max(1, Math.round(rect.height * dpr));
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
      }
      gl.viewport(0, 0, w, h);
    }

    resize();
    const ro = new ResizeObserver(resize);
    ro.observe(hero);

    function onMove(ev) {
      const rect = hero.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const pt = ev.touches ? ev.touches[0] : ev;
      targetPtr.x = Math.max(0, Math.min(1, (pt.clientX - rect.left) / rect.width));
      targetPtr.y = Math.max(0, Math.min(1, (pt.clientY - rect.top) / rect.height));
      targetHover = 1.0;
    }

    function onLeave() {
      targetHover = 0.22;
    }

    hero.addEventListener('pointermove', onMove, { passive: true });
    hero.addEventListener('pointerleave', onLeave, { passive: true });
    hero.addEventListener('touchmove', onMove, { passive: true });
    hero.addEventListener('touchend', onLeave, { passive: true });

    const io = new IntersectionObserver(
      (entries) => {
        inView = entries[0]?.isIntersecting ?? true;
        if (inView && !rafId) {
          lastTs = performance.now();
          rafId = requestAnimationFrame(frame);
        }
      },
      { threshold: 0.01 }
    );
    io.observe(hero);

    function frame(ts) {
      if (!inView || document.hidden) {
        rafId = 0;
        return;
      }
      const dt = Math.min(0.05, Math.max(0.001, (ts - lastTs) / 1000));
      lastTs = ts;
      elapsed = (elapsed + dt) % 16.0;

      const k = 1 - Math.exp(-dt * 9.0);
      const prevX = smoothPtr.x;
      const prevY = smoothPtr.y;
      smoothPtr.x += (targetPtr.x - smoothPtr.x) * k;
      smoothPtr.y += (targetPtr.y - smoothPtr.y) * k;
      ptrVel.x = ptrVel.x * 0.85 + ((smoothPtr.x - prevX) / dt) * 0.15;
      ptrVel.y = ptrVel.y * 0.85 + ((smoothPtr.y - prevY) / dt) * 0.15;
      smoothHover += (targetHover - smoothHover) * (1 - Math.exp(-dt * 4.5));

      const heroH = Math.max(1, hero.offsetHeight);
      const scrollNorm = Math.max(0, Math.min(1, window.scrollY / heroH));

      gl.uniform2f(uRes, canvas.width, canvas.height);
      gl.uniform2f(uPtr, smoothPtr.x, smoothPtr.y);
      gl.uniform2f(uVel, ptrVel.x, ptrVel.y);
      gl.uniform1f(uTime, elapsed);
      gl.uniform1f(uScroll, scrollNorm);
      gl.uniform1f(uHover, smoothHover);

      gl.drawArrays(gl.TRIANGLES, 0, 3);
      rafId = requestAnimationFrame(frame);
    }

    document.addEventListener('visibilitychange', () => {
      if (!document.hidden && inView && !rafId) {
        lastTs = performance.now();
        rafId = requestAnimationFrame(frame);
      }
    });

    rafId = requestAnimationFrame(frame);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initBloodHeroShader, { once: true });
  } else {
    initBloodHeroShader();
  }
})();
