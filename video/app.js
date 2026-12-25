import { createBloodShader } from './shaders.js';
import { createTreemapRenderer } from './treemap-gl.js';

const clamp = (x, lo = 0, hi = 1) => Math.max(lo, Math.min(hi, x));
const lerp = (a, b, u) => a + (b - a) * u;
const prog = (t, t0, t1, ease = (u) => u) => ease(clamp((t - t0) / Math.max(t1 - t0, 1e-4)));
const easeOut = (u) => 1 - Math.pow(1 - u, 3);
const easeOutQuart = (u) => 1 - Math.pow(1 - u, 4);
const easeIn = (u) => u * u * u;
const smoothstep = (u) => u * u * (3 - 2 * u);
const overshoot = (u) => {
  const c1 = 1.70158;
  const c3 = c1 + 1;
  return 1 + c3 * Math.pow(u - 1, 3) + c1 * Math.pow(u - 1, 2);
};

// Deterministic pseudo-random for embers & conduit particles
const hash = (n) => {
  const s = Math.sin(n * 127.1 + 311.7) * 43758.5453;
  return s - Math.floor(s);
};

const EMBERS = Array.from({ length: 44 }, (_, i) => ({
  x: hash(i * 3.1),
  y: hash(i * 7.7),
  r: 1.4 + hash(i * 11.3) * 3.2,
  speed: 0.035 + hash(i * 13.7) * 0.06,
  drift: (hash(i * 17.9) - 0.5) * 0.03,
  alpha: 0.25 + hash(i * 19.1) * 0.55,
}));

const TM_TILES = [
  { id: 'data', x: 16, y: 16, w: 628, h: 610, fill: 0.62, phase: 0.4, unsafe: false },
  { id: 'main', x: 660, y: 16, w: 452, h: 610, fill: 0.86, phase: 2.1, unsafe: false },
  { id: 'readme', x: 1128, y: 16, w: 316, h: 270, fill: 0.78, phase: 3.7, unsafe: false },
  { id: 'jp', x: 1128, y: 302, w: 316, h: 242, fill: 0.68, phase: 5.0, unsafe: false },
  { id: 'evil', x: 1128, y: 560, w: 256, h: 66, fill: 0.55, phase: 1.2, unsafe: true },
  { id: 'etc', x: 1400, y: 560, w: 44, h: 66, fill: 0.45, phase: 4.1, unsafe: true },
];

const CMD_STR = 'brew install suwupnil/tap/bld';

const IMPACT_TIMES = [0.0, 4.0, 7.7, 12.0, 16.5, 18.0, 20.0];

function impactDecay(t, tau = 0.16) {
  let v = 0;
  for (const ti of IMPACT_TIMES) {
    if (t >= ti && t - ti < 0.7) {
      v = Math.max(v, Math.exp(-(t - ti) / tau));
    }
  }
  return v;
}

async function init() {
  const tl = await fetch('timeline.json').then((r) => r.json());
  window.__BLD_DURATION__ = tl.duration;

  // Wait for fonts & all images so Frame 0 is spotless
  await document.fonts.ready;
  await Promise.all(
    Array.from(document.querySelectorAll('img')).map((img) =>
      img.complete ? Promise.resolve() : new Promise((res) => { img.onload = res; img.onerror = res; })
    )
  );

  const bgCanvas = document.getElementById('bg-gl');
  const shader = createBloodShader(bgCanvas);
  const tmCanvas = document.getElementById('treemap-gl');
  const tmRenderer = createTreemapRenderer(tmCanvas);
  const embersCtx = document.getElementById('embers-canvas').getContext('2d');
  const conduitCtx = document.getElementById('conduit-canvas').getContext('2d');

  window.__BLD_GL_INFO__ = shader.glInfo;

  const $ = (id) => document.getElementById(id);
  const scenes = {
    b01: $('b01'), b02: $('b02'), b03: $('b03'), b04: $('b04'),
    b05: $('b05'), b06: $('b06'), b07: $('b07'), b08: $('b08'), b09: $('b09'),
  };

  function showScene(key, alpha, transform = '') {
    const el = scenes[key];
    el.style.opacity = String(clamp(alpha));
    el.style.transform = transform;
    el.style.visibility = alpha > 0.002 ? 'visible' : 'hidden';
  }

  function drawEmbers(t, strength) {
    embersCtx.clearRect(0, 0, 1920, 1080);
    if (strength <= 0.01) return;
    for (let i = 0; i < EMBERS.length; i++) {
      const e = EMBERS[i];
      const y = ((e.y - t * e.speed) % 1 + 1) % 1;
      const x = ((e.x + Math.sin(t * 0.8 + i) * 0.012 + t * e.drift) % 1 + 1) % 1;
      const px = x * 1920;
      const py = y * 1080;
      const grad = embersCtx.createRadialGradient(px, py, 0, px, py, e.r * 3.8);
      grad.addColorStop(0, `rgba(255, 110, 92, ${e.alpha * strength})`);
      grad.addColorStop(0.4, `rgba(232, 36, 60, ${e.alpha * 0.45 * strength})`);
      grad.addColorStop(1, 'rgba(232, 36, 60, 0)');
      embersCtx.fillStyle = grad;
      embersCtx.beginPath();
      embersCtx.arc(px, py, e.r * 3.8, 0, Math.PI * 2);
      embersCtx.fill();
    }
  }

  function drawConduit(t, unfoldU, slamPulse) {
    conduitCtx.clearRect(0, 0, 1480, 860);
    if (unfoldU <= 0.05) return;
    const cx = 740;
    const yTop = lerp(430, 196, unfoldU);
    const yBot = lerp(430, 678, unfoldU);
    const amp = 26 * unfoldU;

    const buildPath = (ctx) => {
      ctx.beginPath();
      ctx.moveTo(cx, yBot);
      const steps = 60;
      for (let i = 1; i <= steps; i++) {
        const u = i / steps;
        const y = lerp(yBot, yTop, u);
        const wave = Math.sin(u * Math.PI * 2.5 - t * 3.6) * amp * Math.sin(u * Math.PI);
        ctx.lineTo(cx + wave, y);
      }
    };

    // Outer scarlet halo
    conduitCtx.save();
    conduitCtx.lineCap = 'round';
    buildPath(conduitCtx);
    conduitCtx.strokeStyle = `rgba(255, 78, 53, ${(0.28 + 0.25 * slamPulse) * unfoldU})`;
    conduitCtx.lineWidth = 30;
    conduitCtx.shadowColor = 'rgba(255, 78, 53, 0.9)';
    conduitCtx.shadowBlur = 36;
    conduitCtx.stroke();

    // Inner bright blood filament
    buildPath(conduitCtx);
    const grad = conduitCtx.createLinearGradient(0, yBot, 0, yTop);
    grad.addColorStop(0, 'rgba(184, 18, 36, 0.9)');
    grad.addColorStop(0.5, 'rgba(255, 90, 82, 0.98)');
    grad.addColorStop(1, 'rgba(255, 190, 178, 0.98)');
    conduitCtx.strokeStyle = grad;
    conduitCtx.lineWidth = 7.5;
    conduitCtx.shadowBlur = 16;
    conduitCtx.stroke();

    // Rising glowing blood bubbles inside conduit
    for (let bi = 0; bi < 12; bi++) {
      const u = ((t * 0.55 + bi / 12) % 1);
      const y = lerp(yBot, yTop, u);
      const x = cx + Math.sin(u * Math.PI * 2.5 - t * 3.6) * amp * Math.sin(u * Math.PI);
      const r = 4.2 + (bi % 3) * 2.4;
      conduitCtx.beginPath();
      conduitCtx.arc(x, y, r, 0, Math.PI * 2);
      conduitCtx.fillStyle = `rgba(255, 224, 214, ${0.88 * Math.sin(u * Math.PI) * unfoldU})`;
      conduitCtx.shadowColor = 'rgba(255, 90, 82, 1)';
      conduitCtx.shadowBlur = 14;
      conduitCtx.fill();
    }
    conduitCtx.restore();
  }

  window.renderAt = function renderAt(t) {
    t = clamp(t, 0, tl.duration);

    // Debug contact-sheet label toggle
    const badge = $('debug-badge');
    if (window.__BLD_DEBUG_LABEL__) {
      badge.textContent = window.__BLD_DEBUG_LABEL__;
      badge.style.display = 'block';
    } else {
      badge.style.display = 'none';
    }

    const imp = impactDecay(t, 0.14);
    const s = tl.scenes;

    // Determine WebGL2 backdrop shader state
    let mode = 0.0;
    let fluidLevel = 0.0;
    let velocity = 0.4;
    let darkness = 0.12;
    let ptrX = 0.5;
    let ptrY = 0.5;
    let ptrVx = 0.0;
    let vignette = 0.58;
    let flash = imp * 0.22;

    if (t < 2.00) {
      // B01: Swirling dark marbled crimson silk vortex with deep obsidian center pocket
      mode = 3.0;
      darkness = 0.56;
      vignette = 0.72;
    } else if (t < 4.00) {
      // B02: Live rising blood-fluid meniscus!
      mode = 1.0;
      const uRise = prog(t, 2.0, 3.92, (u) => Math.pow(u, 0.85));
      fluidLevel = lerp(0.08, 0.86, uRise);
      velocity = 0.65 + 0.35 * Math.sin(uRise * Math.PI);
      ptrX = 0.25 + 0.5 * Math.sin(t * 2.2);
      ptrVx = Math.cos(t * 2.2) * 0.7;
      darkness = 0.14;
      vignette = 0.54;
    } else if (t < 6.00) {
      // B03: Full-window marbled blood celebration glass
      mode = 2.0;
      darkness = 0.18;
      vignette = 0.52;
    } else if (t < 9.50) {
      // B04: Dark obsidian crimson studio backdrop
      mode = 0.0;
      darkness = 0.34;
      vignette = 0.70;
    } else if (t < 12.00) {
      // B05: Deep obsidian cauldron behind live blood treemap window
      mode = 0.0;
      darkness = t >= 11.50 ? 0.68 : 0.38;
      vignette = 0.74;
      flash = imp * 0.16;
    } else if (t < 14.50) {
      mode = 0.0;
      darkness = 0.28;
      vignette = 0.66;
    } else if (t < 16.50) {
      mode = 0.0;
      darkness = 0.30;
      vignette = 0.66;
    } else if (t < 20.00) {
      // B08: Deep glowing crimson vortex behind 3D isometric glass stack
      mode = 3.0;
      darkness = t >= 19.50 ? 0.78 : 0.58;
      vignette = 0.78;
    } else {
      // B09: Closing bookend swirling crimson silk with deep obsidian center
      mode = 3.0;
      darkness = 0.58;
      vignette = 0.74;
    }

    shader.draw({
      time: t,
      mode,
      fluidLevel,
      velocity,
      pointerX: ptrX,
      pointerY: ptrY,
      pointerVx: ptrVx,
      aberration: imp * 0.78,
      flash,
      grain: 0.72,
      vignette,
      darkness,
    });

    // Subtle floating embers on Title Card, 3D stack, and Outro
    let emberAmt = 0;
    if (t < 2.0) emberAmt = 0.92;
    else if (t >= 16.5 && t < 19.6) emberAmt = 0.65;
    else if (t >= 20.0) emberAmt = 0.88;
    drawEmbers(t, emberAmt);

    // Top chrome watermark visible only during app acts (B02–B08)
    const chromeOn = (t >= 2.0 && t < 20.0) ? 1 : 0;
    const chromeEl = $('top-chrome');
    chromeEl.style.opacity = String(chromeOn);
    if (chromeOn) {
      const chapters = [
        [2.0, '01 · LIQUID COMPRESS'],
        [4.0, '02 · VERIFIED RESULT'],
        [6.0, '03 · 390 MB BENCHMARK'],
        [9.5, '04 · BLOOD-TANK TREEMAP'],
        [12.0, '05 · SECURITY & RATIOS'],
        [14.5, '06 · ENGINE FOOTPRINT'],
        [16.5, '07 · ARCHITECTURE STACK'],
      ];
      let lbl = chapters[0][1];
      for (const [ct, text] of chapters) if (t >= ct) lbl = text;
      $('chapter-label').textContent = lbl;
    }

    // ---- B01: Hero Hook (0.00 - 2.00s) — Instant non-black Frame 0! ----
    if (t < 2.02) {
      const creep = lerp(1.0, 1.045, prog(t, 0.0, 2.0));
      // Visible right on frame 0 (alpha 1.0!) — zero black fade-in
      showScene('b01', t < 1.92 ? 1 : 1 - prog(t, 1.92, 2.0), `scale(${creep})`);
      $('b01-rule').style.transform = `scaleX(${lerp(0.86, 1.0, prog(t, 0.0, 0.55, easeOut))})`;
      $('b01-sub').style.opacity = String(lerp(0.85, 1.0, prog(t, 0.0, 0.35)));
      $('b01-meta').style.opacity = String(lerp(0.72, 1.0, prog(t, 0.15, 0.65)));
    } else {
      showScene('b01', 0);
    }

    // ---- B02: Drop & Liquid Rise (2.00 - 4.00s) ----
    if (t >= 1.98 && t < 4.02) {
      const uIn = prog(t, 2.00, 2.65, easeOut);
      const uOut = t > 3.82 ? prog(t, 3.82, 4.00, easeIn) : 0;
      const rotY = lerp(-14, 0, uIn) + lerp(0, 6, uOut);
      const rotX = lerp(7, 0, uIn);
      const scale = lerp(0.92, 1.0, uIn) * lerp(1.0, 1.08, uOut);
      showScene('b02', t < 2.08 ? prog(t, 1.98, 2.12, easeOut) : (1 - uOut), `translateY(${lerp(28, 0, uIn)}px)`);
      $('b02-frame').style.transform = `perspective(1400px) rotateY(${rotY}deg) rotateX(${rotX}deg) scale(${scale})`;
      const morph = prog(t, 2.48, 2.95, smoothstep);
      $('b02-img-empty').style.opacity = String(1 - morph);
      $('b02-img-rise').style.opacity = String(morph);
      const uBar = prog(t, 2.15, 3.92, (u) => Math.pow(u, 0.88));
      $('b02-mb').textContent = String(Math.round(lerp(0, 390, uBar)));
      $('b02-fill').style.width = `${(uBar * 100).toFixed(1)}%`;
      $('b02-foot').textContent = uBar < 0.7 ? 'compressing corpus · deflate -6 · Metal active' : 'verifying archive integrity · finishing…';
    } else {
      showScene('b02', 0);
    }

    // ---- B03: Celebration Smash (4.00 - 6.00s) ----
    if (t >= 3.98 && t < 6.04) {
      const uPop = prog(t, 4.00, 4.38, overshoot);
      const uExit = t > 5.75 ? prog(t, 5.75, 6.00, easeIn) : 0;
      const sc = lerp(0.91, 1.0, clamp(uPop, 0, 1.1)) * lerp(1.0, 0.94, uExit);
      showScene('b03', (1 - uExit), `translateX(${lerp(0, -140, uExit)}px) scale(${sc})`);
      $('b03-frame').style.transform = `perspective(1400px) rotateY(${lerp(10, 2, prog(t, 4.0, 6.0, easeOut))}deg)`;
      const uCh = prog(t, 4.25, 4.70, easeOut);
      $('b03-chips').style.opacity = String(uCh);
      $('b03-chips').style.transform = `translateY(${lerp(18, 0, uCh)}px)`;
    } else {
      showScene('b03', 0);
    }

    // ---- B04: Benchmark Smash Race (6.00 - 9.50s) ----
    if (t >= 5.98 && t < 9.52) {
      const uIn = prog(t, 6.00, 6.38, easeOutQuart);
      const uExit = t > 9.25 ? prog(t, 9.25, 9.50, easeIn) : 0;
      showScene('b04', 1 - uExit, `translateX(${lerp(96, 0, uIn) + lerp(0, -90, uExit)}px)`);

      // bld finishes 24.27s in 1.50s (6.20 -> 7.70s)
      const uBld = prog(t, 6.20, 7.70, (u) => 1 - Math.pow(1 - u, 1.8));
      const bldSec = lerp(0, 24.27, uBld);
      $('bld-bar').style.width = `${(uBld * 100).toFixed(2)}%`;
      $('bld-timer').textContent = `${bldSec.toFixed(2).padStart(5, '0')} s`;

      // Keka crawls accurately at 1/3.3x speed during race, then fast-forwards ghost finish
      let kekaSec = 0;
      let kekaPct = 0;
      if (t < 7.70) {
        const uReal = prog(t, 6.20, 7.70);
        kekaSec = lerp(0, 24.27, uReal);
        kekaPct = (kekaSec / 80.03) * 100;
      } else {
        const uCatch = prog(t, 7.70, 8.70, easeOutQuart);
        kekaSec = lerp(24.27, 80.03, uCatch);
        kekaPct = lerp(30.3, 100, uCatch);
      }
      $('keka-bar').style.width = `${kekaPct.toFixed(2)}%`;
      $('keka-timer').textContent = kekaSec >= 60 ? `1:${(kekaSec - 60).toFixed(2).padStart(5, '0')}` : `${kekaSec.toFixed(2).padStart(5, '0')} s`;

      // Stamp slam at 7.70s!
      const uStamp = prog(t, 7.70, 7.98, overshoot);
      const stampEl = $('b04-stamp');
      if (t < 7.68) {
        stampEl.style.opacity = '0';
      } else {
        const sShake = Math.exp(-(t - 7.70) * 18) * Math.sin((t - 7.70) * 58) * 6;
        stampEl.style.opacity = '1';
        stampEl.style.transform = `scale(${lerp(1.45, 1.0, clamp(uStamp, 0, 1.08))}) rotate(${lerp(-9, -2.5, uStamp) + sShake * 0.25}deg)`;
      }
    } else {
      showScene('b04', 0);
    }

    // ---- B05: Blood-Tank Treemap with Live WebGL2 Waves + Cursor Wake (9.50 - 12.00s) ----
    if (t >= 9.48 && t < 12.02) {
      const uIn = prog(t, 9.50, 9.95, easeOutQuart);
      const uPocket = t > 11.50 ? prog(t, 11.50, 12.00, easeIn) : 0;
      const sc = lerp(0.93, 1.0, uIn) * lerp(1.0, 0.96, uPocket);
      showScene('b05', clamp(uIn * 1.4) * (1 - uPocket * 0.65), `scale(${sc})`);

      // Smooth cursor sweep stirring data.bin -> main.blood -> back to click data.bin!
      const uCur = prog(t, 9.80, 10.90, smoothstep);
      let px, py, pvx;
      if (t < 10.45) {
        const u1 = prog(t, 9.80, 10.45, smoothstep);
        px = lerp(180, 940, u1);
        py = lerp(310, 190 + Math.sin(u1 * Math.PI) * -45, u1);
        pvx = 0.85 * Math.sin(u1 * Math.PI);
      } else {
        const u2 = prog(t, 10.45, 10.90, smoothstep);
        px = lerp(940, 420, u2);
        py = lerp(190, 310, u2);
        pvx = -0.82 * Math.sin(u2 * Math.PI);
      }
      const selected = t >= 10.90 ? 'data' : 'main';
      tmRenderer.renderTiles(TM_TILES, t * 1.15, px, py, pvx, selected);

      const cur = $('tm-cursor');
      cur.style.left = `${px}px`;
      cur.style.top = `${py}px`;
      const clickPop = (t >= 10.88 && t < 11.08) ? lerp(0.75, 1.15, (t - 10.88) / 0.2) : 1.0;
      cur.style.transform = `translate(-50%, -50%) scale(${clickPop})`;

      // Detail card pops open at 10.90s click!
      const uDet = prog(t, 10.90, 11.18, overshoot);
      const det = $('tm-detail');
      det.style.opacity = t >= 10.90 ? '1' : '0';
      det.style.transform = `scale(${lerp(0.84, 1.0, clamp(uDet, 0, 1.05))})`;
      $('tm-foot-left').innerHTML = selected === 'data'
        ? '<span style="color:#ff5a52;">●</span>&nbsp; assets/data.bin'
        : '<span style="color:#ff5a52;">●</span>&nbsp; src/main.blood';
      $('tm-foot-right').textContent = selected === 'data' ? '4.1 KB · 4.1 KB · -0.1%' : '2.9 KB · 64 B · 97.8%';
    } else {
      showScene('b05', 0);
    }

    // ---- B06: Security List & Zip Slip Block (12.00 - 14.50s) ----
    if (t >= 11.98 && t < 14.54) {
      const uIn = prog(t, 12.00, 12.38, easeOutQuart);
      const uExit = t > 14.25 ? prog(t, 14.25, 14.50, easeIn) : 0;
      showScene('b06', (1 - uExit), `translateY(${lerp(24, 0, uIn)}px)`);
      const uZoom = prog(t, 12.25, 13.65, easeOut);
      const z = lerp(1.0, 1.018, uZoom);
      $('b06-zoom-wrap').style.transform = `scale(${z})`;
      $('b06-slip-focus').style.opacity = String(prog(t, 12.60, 12.95, easeOut));
      $('b06-frame').style.transform = `perspective(1500px) rotateY(${lerp(8, 2, uIn)}deg)`;
    } else {
      showScene('b06', 0);
    }

    // ---- B07: Console Logs & Tiny Footprint (14.50 - 16.50s) ----
    if (t >= 14.48 && t < 16.54) {
      const uIn = prog(t, 14.50, 14.88, easeOut);
      const uExit = t > 16.25 ? prog(t, 16.25, 16.50, easeIn) : 0;
      showScene('b07', (1 - uExit));
      $('b07-frame').style.transform = `perspective(1500px) rotateY(8deg) translateY(${lerp(36, 0, uIn)}px)`;
      const beats = tl.scenes.b07_logs.beats;
      beats.forEach((bt, i) => {
        const u = prog(t, bt - 0.12, bt + 0.24, easeOut);
        const row = $(`sr-${i}`);
        row.style.opacity = String(u);
        row.style.transform = `translateY(${lerp(26, 0, u)}px)`;
      });
    } else {
      showScene('b07', 0);
    }

    // ---- B08: 3D Isometric Glass Stack (16.50 - 20.00s) ----
    if (t >= 16.48 && t < 20.02) {
      const uUnfold = prog(t, 16.50, 17.28, smoothstep);
      const uPocket = t > 19.50 ? prog(t, 19.50, 20.00, easeIn) : 0;
      const slamPulse = t >= 18.0 ? Math.exp(-(t - 18.0) * 6.0) : 0;
      showScene('b08', (1 - uPocket * 0.65));

      const rotX = lerp(0, 56, uUnfold) + Math.sin(t * 0.9) * 2.2 * uUnfold;
      const rotZ = lerp(0, -32, uUnfold) + Math.cos(t * 0.7) * 2.6 * uUnfold;
      const worldX = -150 * uUnfold;

      $('sp-bottom').style.transform = `translate(-50%, -50%) translateX(${worldX}px) rotateX(${rotX}deg) rotateZ(${rotZ}deg) translateZ(${lerp(-18, -238, uUnfold)}px) translateY(${lerp(0, 224, uUnfold)}px)`;
      $('sp-mid').style.transform = `translate(-50%, -50%) translateX(${worldX}px) rotateX(${rotX}deg) rotateZ(${rotZ}deg) translateZ(${lerp(0, 0, uUnfold)}px) translateY(${lerp(0, 0, uUnfold)}px)`;
      $('sp-top').style.transform = `translate(-50%, -50%) translateX(${worldX}px) rotateX(${rotX}deg) rotateZ(${rotZ}deg) translateZ(${lerp(18, 240, uUnfold)}px) translateY(${lerp(0, -224, uUnfold)}px) scale(${1 + slamPulse * 0.04})`;

      drawConduit(t, uUnfold, slamPulse);
    } else {
      showScene('b08', 0);
    }

    // ---- B09: Closing CTA Bookend (20.00 - 24.00s) ----
    if (t >= 20.00) {
      // Hard cut straight back to bld. bookend!
      showScene('b09', 1.0, `scale(${lerp(0.96, 1.0, prog(t, 20.0, 20.38, easeOut))})`);
      const uType = prog(t, 20.30, 21.10);
      const nChars = Math.round(uType * CMD_STR.length);
      $('cta-cmd').textContent = CMD_STR.slice(0, nChars);
      const caretOn = (Math.floor(t * 2.4) % 2 === 0) || uType < 1;
      $('cta-caret').style.opacity = caretOn ? '1' : '0';
      const uLinks = prog(t, 21.25, 21.75, easeOut);
      $('cta-links').style.opacity = String(uLinks);
      $('cta-links').style.transform = `translateY(${lerp(16, 0, uLinks)}px)`;
    } else {
      showScene('b09', 0);
    }
  };

  window.renderAt(0);
  window.__BLD_READY__ = true;
}

init().catch((err) => {
  window.__BLD_ERR__ = err.stack || String(err);
  console.error(err);
});
