/* app.js — Zero-dependency interactions for bld. landing page.
 * Handles sticky nav, install/CLI copy bars, morphing showcase + 3D tilt,
 * launch video fallback, animated benchmark race, interactive marbled blood-tank
 * treemap canvas, and format matrix filtering.
 */
(() => {
  'use strict';

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* ---------- Copy helper ---------- */
  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch (_) {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      let ok = false;
      try { ok = document.execCommand('copy'); } catch (__) { ok = false; }
      ta.remove();
      return ok;
    }
  }

  /* ---------- Sticky Nav ---------- */
  const nav = document.getElementById('site-nav');
  if (nav) {
    const syncNav = () => nav.classList.toggle('scrolled', window.scrollY > 32);
    syncNav();
    window.addEventListener('scroll', syncNav, { passive: true });
  }

  /* ---------- Scroll Reveal ---------- */
  const reveals = document.querySelectorAll('.reveal');
  if (reducedMotion || !('IntersectionObserver' in window)) {
    reveals.forEach((el) => el.classList.add('in'));
  } else {
    const revIO = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            entry.target.classList.add('in');
            revIO.unobserve(entry.target);
          }
        }
      },
      { threshold: 0.08, rootMargin: '0px 0px -40px 0px' }
    );
    reveals.forEach((el) => revIO.observe(el));
  }

  /* ---------- Hero Install Bar ---------- */
  const INSTALL_CMDS = {
    brew: 'brew install suwupnil/tap/bld',
    source: 'git clone https://github.com/suwupnil/bld && cd bld && ./build.sh',
  };
  const heroTabs = document.querySelectorAll('[data-install]');
  const heroCmdBtn = document.getElementById('hero-copy-btn');
  const heroCmdText = document.getElementById('hero-cmd-text');
  const heroCopyLabel = document.getElementById('hero-copy-label');

  heroTabs.forEach((tab) => {
    tab.addEventListener('click', () => {
      const key = tab.getAttribute('data-install');
      const cmd = INSTALL_CMDS[key];
      if (!cmd) return;
      heroTabs.forEach((t) => t.setAttribute('aria-selected', String(t === tab)));
      heroCmdBtn.setAttribute('data-command', cmd);
      heroCmdText.innerHTML = `<span class="prompt">$</span>${cmd}`;
    });
  });

  if (heroCmdBtn) {
    let resetTimer = 0;
    heroCmdBtn.addEventListener('click', async () => {
      const cmd = heroCmdBtn.getAttribute('data-command') || '';
      const ok = await copyText(cmd);
      if (!ok) return;
      heroCmdBtn.setAttribute('data-copied', 'true');
      heroCopyLabel.textContent = 'copied';
      clearTimeout(resetTimer);
      resetTimer = setTimeout(() => {
        heroCmdBtn.removeAttribute('data-copied');
        heroCopyLabel.textContent = 'copy';
      }, 1700);
    });
  }

  /* ---------- Interactive App Showcase + 3D Tilt ---------- */
  const SHOTS = {
    treemap: {
      src: 'assets/browse-map-leech.webp',
      alt: 'bld marbled blood-tank treemap showing selected white rim and tile detail card',
      w: 1720,
      h: 1160,
      caption: '<strong>Blood Treemap</strong> — Instanced Metal blood-tank vessels with live cursor wake, white selection rim, and inline detail card.',
      hasVariant: true,
    },
    compress: {
      src: 'assets/compress-empty.webp',
      alt: 'bld compact Compress panel with 6-stop slider, AES-256 checkbox, and obsidian glass chrome',
      w: 880,
      h: 1292,
      caption: '<strong>Compress</strong> — Compact drop zone, 6-stop compression slider (Store → Ultra), split size, AES-256 guard, and safe Trash toggle.',
      hasVariant: false,
    },
    fluid: {
      src: 'assets/fluid-rising.webp',
      alt: 'bld rising marbled blood fluid at 58 percent behind the Compress UI',
      w: 880,
      h: 1292,
      caption: '<strong>Fluid Fill</strong> — Real-time marbled crimson liquid rising at 58% behind the native AppKit controls with a backlit wave crest.',
      hasVariant: false,
    },
    celebrate: {
      src: 'assets/fluid-celebrate.webp',
      alt: 'bld marbled crimson glass celebration overlay displaying 132 MB in 24.3 s',
      w: 880,
      h: 1292,
      caption: '<strong>Celebration</strong> — Full-window marbled blood-glass reveal after verified exit 0, displaying the real 390 MB → 132 MB run.',
      hasVariant: false,
    },
    list: {
      src: 'assets/browse-list.webp',
      alt: 'bld archive browse list highlighting Zip Slip traversal entries in crimson warning rows',
      w: 1720,
      h: 1160,
      caption: '<strong>Archive List</strong> — Virtualized NSTableView with Unicode paths, compression ratios, and instant red SLIP flags on traversal entries.',
      hasVariant: false,
    },
    logs: {
      src: 'assets/logs.webp',
      alt: 'bld collapsible console logs drawer displaying probed tools and Metal status',
      w: 1720,
      h: 1584,
      caption: '<strong>Console Logs</strong> — Collapsible live diagnostics ring showing zero-shell probes, Metal device init, and scrubbed command events.',
      hasVariant: false,
    },
  };

  const shotTabs = document.querySelectorAll('[data-shot]');
  const shotImg = document.getElementById('showcase-img');
  const shotTilt = document.getElementById('showcase-tilt');
  const shotCaption = document.getElementById('showcase-caption');
  const treemapVariant = document.getElementById('treemap-variant');
  const variantBtns = treemapVariant ? treemapVariant.querySelectorAll('.mini-pill') : [];

  function swapImage(src, alt, w, h) {
    if (!shotImg || !shotTilt) return;
    if (reducedMotion) {
      shotImg.src = src;
      shotImg.alt = alt;
      if (w && h) { shotImg.width = w; shotImg.height = h; }
      return;
    }
    shotTilt.classList.add('switching');
    const pre = new Image();
    pre.onload = () => {
      setTimeout(() => {
        shotImg.src = src;
        shotImg.alt = alt;
        if (w && h) { shotImg.width = w; shotImg.height = h; }
        shotTilt.classList.remove('switching');
      }, 90);
    };
    pre.onerror = () => {
      shotImg.src = src;
      shotTilt.classList.remove('switching');
    };
    pre.src = src;
  }

  shotTabs.forEach((btn, idx) => {
    btn.addEventListener('click', () => {
      const key = btn.getAttribute('data-shot');
      const item = SHOTS[key];
      if (!item) return;
      shotTabs.forEach((t) => t.setAttribute('aria-selected', String(t === btn)));
      if (treemapVariant) treemapVariant.hidden = !item.hasVariant;
      if (item.hasVariant && variantBtns.length) {
        variantBtns.forEach((v, i) => v.classList.toggle('active', i === 0));
      }
      shotCaption.innerHTML = item.caption;
      swapImage(item.src, item.alt, item.w, item.h);
    });
    btn.addEventListener('keydown', (ev) => {
      if (ev.key !== 'ArrowRight' && ev.key !== 'ArrowLeft') return;
      ev.preventDefault();
      const next = (idx + (ev.key === 'ArrowRight' ? 1 : shotTabs.length - 1)) % shotTabs.length;
      shotTabs[next].focus();
      shotTabs[next].click();
    });
  });

  variantBtns.forEach((vb) => {
    vb.addEventListener('click', () => {
      variantBtns.forEach((x) => x.classList.toggle('active', x === vb));
      swapImage(vb.getAttribute('data-variant'), vb.getAttribute('data-alt'), 1720, 1160);
    });
  });

  if (shotTilt && !reducedMotion) {
    const stage = shotTilt.parentElement;
    stage.addEventListener('pointermove', (ev) => {
      const rect = shotTilt.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const nx = (ev.clientX - rect.left) / rect.width;
      const ny = (ev.clientY - rect.top) / rect.height;
      const rx = (0.5 - ny) * 6.5;
      const ry = (nx - 0.5) * 7.5;
      shotTilt.style.transform = `rotateX(${rx.toFixed(2)}deg) rotateY(${ry.toFixed(2)}deg)`;
      shotTilt.style.setProperty('--gx', `${(nx * 100).toFixed(1)}%`);
      shotTilt.style.setProperty('--gy', `${(ny * 100).toFixed(1)}%`);
    });
    stage.addEventListener('pointerleave', () => {
      shotTilt.style.transform = 'rotateX(0deg) rotateY(0deg)';
    });
  }

  /* ---------- Launch Video Fallback ---------- */
  const video = document.getElementById('launch-video');
  const videoFallback = document.getElementById('cinema-fallback');
  if (video && videoFallback) {
    video.addEventListener('error', () => {
      videoFallback.hidden = false;
    });
    video.addEventListener('loadedmetadata', () => {
      videoFallback.hidden = true;
    });
    // Also detect missing source if browser silently emits networkState = NETWORK_NO_SOURCE
    setTimeout(() => {
      if (video.networkState === HTMLMediaElement.NETWORK_NO_SOURCE || (video.readyState === 0 && video.error)) {
        videoFallback.hidden = false;
      }
    }, 1200);
  }

  /* ---------- Animated Benchmark Race ---------- */
  const BLD_SEC = 24.27;
  const KEKA_SEC = 80.03;
  const bldFill = document.getElementById('bld-fill');
  const kekaFill = document.getElementById('keka-fill');
  const bldStat = document.getElementById('bld-stat');
  const kekaStat = document.getElementById('keka-stat');
  const bldWrap = document.getElementById('bld-bar-wrap');
  const kekaWrap = document.getElementById('keka-bar-wrap');
  const benchClock = document.getElementById('bench-clock');
  const benchReplay = document.getElementById('bench-replay');
  let raceRaf = 0;

  function formatRaceClock(sec) {
    if (sec >= 60) {
      const m = Math.floor(sec / 60);
      const s = (sec - m * 60).toFixed(2).padStart(5, '0');
      return `${m}:${s}`;
    }
    return `${sec.toFixed(2)} s`;
  }

  function applyRaceState(simSec) {
    const bldFrac = Math.min(1, simSec / BLD_SEC);
    const kekaFrac = Math.min(1, simSec / KEKA_SEC);
    const bldWidth = (bldFrac * (BLD_SEC / KEKA_SEC)) * 100;
    const kekaWidth = kekaFrac * 100;

    if (bldFill) {
      bldFill.style.width = `${bldWidth.toFixed(2)}%`;
      bldFill.classList.toggle('done-bld', bldFrac >= 1);
    }
    if (kekaFill) kekaFill.style.width = `${kekaWidth.toFixed(2)}%`;
    if (bldWrap) bldWrap.setAttribute('aria-valuenow', String(Math.round(bldFrac * 100)));
    if (kekaWrap) kekaWrap.setAttribute('aria-valuenow', String(Math.round(kekaFrac * 100)));

    if (bldStat) {
      const t = Math.min(simSec, BLD_SEC);
      bldStat.innerHTML = `<strong>${t.toFixed(2)} s</strong> → ${bldFrac >= 1 ? '132 MB · DONE' : `${Math.round(bldFrac * 390)} MB`}`;
    }
    if (kekaStat) {
      const t = Math.min(simSec, KEKA_SEC);
      kekaStat.innerHTML = `<strong>${formatRaceClock(t)}</strong> → ${kekaFrac >= 1 ? '128 MB · DONE' : `${Math.round(kekaFrac * 390)} MB`}`;
    }
    if (benchClock) benchClock.textContent = formatRaceClock(Math.min(simSec, KEKA_SEC));
  }

  function startRace() {
    cancelAnimationFrame(raceRaf);
    if (reducedMotion) {
      applyRaceState(KEKA_SEC);
      return;
    }
    const startTs = performance.now();
    const SPEED = 10.0; // 10x wall-clock preview (8.0s total)
    function tick(now) {
      const simSec = ((now - startTs) / 1000) * SPEED;
      applyRaceState(simSec);
      if (simSec < KEKA_SEC) {
        raceRaf = requestAnimationFrame(tick);
      }
    }
    raceRaf = requestAnimationFrame(tick);
  }

  if (benchReplay) {
    benchReplay.addEventListener('click', startRace);
  }
  const benchSection = document.getElementById('benchmark');
  if (benchSection) {
    if (reducedMotion) {
      applyRaceState(KEKA_SEC);
    } else {
      let playedOnce = false;
      const bIO = new IntersectionObserver(
        (entries) => {
          if (entries[0]?.isIntersecting && !playedOnce) {
            playedOnce = true;
            startRace();
            bIO.disconnect();
          }
        },
        { threshold: 0.3 }
      );
      bIO.observe(benchSection);
    }
  }

  /* ---------- Interactive Blood-Tank Treemap Canvas ---------- */
  const tankCanvas = document.getElementById('blood-tank-canvas');
  const tankPathEl = document.getElementById('tank-path');
  const tankStatsEl = document.getElementById('tank-stats');
  const tankDrainBtn = document.getElementById('tank-drain');

  if (tankCanvas) {
    const ctx = tankCanvas.getContext('2d');
    const ENTRIES = [
      { id: 'data',   label: 'data.bin',          path: 'assets/data.bin',          raw: '4.1 KB', packed: '4.1 KB', saved: '-0.1%', fill: 0.56, unsafe: false, rx: 0,    ry: 0,    rw: 0.45, rh: 1.0,  phase: 0.2 },
      { id: 'main',   label: 'main.blood',        path: 'src/main.blood',           raw: '2.9 KB', packed: '64 B',   saved: '97.8%', fill: 0.78, unsafe: false, rx: 0.45, ry: 0,    rw: 0.33, rh: 1.0,  phase: 1.9 },
      { id: 'readme', label: 'README.md',         path: 'docs/README.md',           raw: '870 B',  packed: '39 B',   saved: '95.5%', fill: 0.68, unsafe: false, rx: 0.78, ry: 0,    rw: 0.22, rh: 0.40, phase: 3.4 },
      { id: 'jp',     label: '日本語ファイル.txt', path: 'assets/日本語ファイル.txt', raw: '840 B',  packed: '41 B',   saved: '95.1%', fill: 0.72, unsafe: false, rx: 0.78, ry: 0.40, rw: 0.22, rh: 0.36, phase: 4.7 },
      { id: 'evil',   label: '../evil_escape.txt',path: '../evil_escape.txt',       raw: '150 B',  packed: '19 B',   saved: '87.3%', fill: 0.42, unsafe: true,  rx: 0.78, ry: 0.76, rw: 0.145,rh: 0.24, phase: 2.5 },
      { id: 'etc',    label: '/etc/passwd_fake',  path: '/etc/passwd_fake',         raw: '30 B',   packed: '24 B',   saved: '20.0%', fill: 0.38, unsafe: true,  rx: 0.925,ry: 0.76, rw: 0.075,rh: 0.24, phase: 5.1 },
    ];

    let selectedId = 'main';
    let hoveredId = null;
    let pointer = { x: -999, y: -999, vx: 0, prevX: -999 };
    let tankW = 900;
    let tankH = 360;
    let drainLevel = 1.0;
    let drainTarget = 1.0;
    let refilling = false;
    let tankVisible = true;
    let tankTime = 0;

    function updateReadout(entry) {
      if (!entry || !tankPathEl || !tankStatsEl) return;
      tankPathEl.textContent = entry.path;
      tankPathEl.classList.toggle('is-unsafe', entry.unsafe);
      tankStatsEl.textContent = `${entry.raw} raw · ${entry.packed} packed · ${entry.saved} saved · ${entry.unsafe ? 'BLOCKED (Zip Slip)' : 'SAFE'}`;
    }

    function resizeTank() {
      const rect = tankCanvas.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      tankW = rect.width;
      tankH = rect.height;
      tankCanvas.width = Math.round(tankW * dpr);
      tankCanvas.height = Math.round(tankH * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    }

    function tileRect(e) {
      const pad = 10;
      const gap = 8;
      const innerW = tankW - pad * 2;
      const innerH = tankH - pad * 2;
      const x = pad + e.rx * innerW + gap * 0.5;
      const y = pad + e.ry * innerH + gap * 0.5;
      const w = e.rw * innerW - gap;
      const h = e.rh * innerH - gap;
      return { x, y, w, h };
    }

    function hitTest(px, py) {
      for (const e of ENTRIES) {
        const r = tileRect(e);
        if (px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h) return e;
      }
      return null;
    }

    function roundRectPath(x, y, w, h, rad) {
      const r = Math.min(rad, w * 0.5, h * 0.5);
      ctx.beginPath();
      ctx.moveTo(x + r, y);
      ctx.lineTo(x + w - r, y);
      ctx.quadraticCurveTo(x + w, y, x + w, y + r);
      ctx.lineTo(x + w, y + h - r);
      ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
      ctx.lineTo(x + r, y + h);
      ctx.quadraticCurveTo(x, y + h, x, y + h - r);
      ctx.lineTo(x, y + r);
      ctx.quadraticCurveTo(x, y, x + r, y);
      ctx.closePath();
    }

    function drawTile(e, t) {
      const { x, y, w, h } = tileRect(e);
      if (w < 6 || h < 6) return;
      const isHover = hoveredId === e.id;
      const isSel = selectedId === e.id;
      const radius = Math.min(11, Math.min(w, h) * 0.12);

      // Outer crimson selection/hover glow
      if (isSel || isHover) {
        ctx.save();
        roundRectPath(x, y, w, h, radius);
        ctx.shadowColor = e.unsafe ? 'rgba(240, 138, 59, 0.55)' : 'rgba(220, 31, 58, 0.65)';
        ctx.shadowBlur = isSel ? 18 : 12;
        ctx.fillStyle = '#0f0507';
        ctx.fill();
        ctx.restore();
      }

      ctx.save();
      roundRectPath(x, y, w, h, radius);
      ctx.clip();

      // Smoky obsidian headspace
      const hsGrad = ctx.createLinearGradient(0, y, 0, y + h);
      hsGrad.addColorStop(0, e.unsafe ? '#1d0a08' : '#120608');
      hsGrad.addColorStop(1, '#090506');
      ctx.fillStyle = hsGrad;
      ctx.fillRect(x, y, w, h);

      // Waterline computation with 3-harmonic wave + cursor Mexican-hat wake
      const effFill = Math.max(0.03, e.fill * drainLevel);
      const baseY = y + h * (1 - effFill);
      const steps = Math.max(18, Math.round(w / 4));
      const amp = reducedMotion ? 0 : Math.min(7, Math.max(2.2, h * 0.024)) * (isHover ? 1.35 + Math.abs(pointer.vx) * 0.6 : 1);

      const wavePts = [];
      for (let i = 0; i <= steps; i++) {
        const xn = i / steps;
        const px = x + xn * w;
        let dy = 0;
        if (!reducedMotion) {
          dy += (
            0.52 * Math.sin(xn * Math.PI * 2 + t * 1.9 + e.phase) +
            0.30 * Math.cos(xn * Math.PI * 4 - t * 2.8 + e.phase * 1.4) +
            0.18 * Math.sin(xn * Math.PI * 6 + t * 4.2 + e.phase * 2.1)
          ) * amp;
          if (isHover) {
            const sigma = Math.max(w * 0.22, 18);
            const dx = (px - pointer.x) / sigma;
            const wake = (1 - dx * dx) * Math.exp(-0.5 * dx * dx);
            const skew = dx * (-pointer.vx * 0.9) * Math.exp(-0.5 * dx * dx);
            dy -= (wake * (0.75 + Math.abs(pointer.vx) * 0.8) + skew) * Math.min(16, h * 0.06);
          }
        }
        wavePts.push({ x: px, y: baseY + dy });
      }

      // Backlit air-chamber glow above crest
      const airGlow = ctx.createLinearGradient(0, baseY - 34, 0, baseY + 4);
      airGlow.addColorStop(0, 'rgba(184, 18, 36, 0)');
      airGlow.addColorStop(1, e.unsafe ? 'rgba(240, 110, 48, 0.28)' : 'rgba(220, 31, 58, 0.30)');
      ctx.fillStyle = airGlow;
      ctx.fillRect(x, baseY - 34, w, 38);

      // Clip inside fluid body
      ctx.save();
      ctx.beginPath();
      ctx.moveTo(wavePts[0].x, wavePts[0].y);
      for (let i = 1; i < wavePts.length; i++) ctx.lineTo(wavePts[i].x, wavePts[i].y);
      ctx.lineTo(x + w, y + h);
      ctx.lineTo(x, y + h);
      ctx.closePath();
      ctx.clip();

      // Marbled crimson gradient body
      const bodyGrad = ctx.createLinearGradient(0, baseY, 0, y + h);
      if (e.unsafe) {
        bodyGrad.addColorStop(0, '#c84b1c');
        bodyGrad.addColorStop(0.35, '#7a1912');
        bodyGrad.addColorStop(1, '#2a0606');
      } else {
        bodyGrad.addColorStop(0, isHover ? '#ee2b3c' : '#d21b30');
        bodyGrad.addColorStop(0.32, '#9e0e20');
        bodyGrad.addColorStop(1, '#2e0309');
      }
      ctx.fillStyle = bodyGrad;
      ctx.fillRect(x, baseY - 30, w, h + 40);

      // Soft marbled plasma lobes drifting inside each vessel
      for (let k = 0; k < 3; k++) {
        const lx = x + w * (0.28 + 0.25 * k + 0.14 * Math.sin(t * (0.55 + k * 0.18) + e.phase + k * 2.1));
        const ly = baseY + (y + h - baseY) * (0.34 + 0.26 * Math.cos(t * (0.48 + k * 0.15) + e.phase * 1.3 + k));
        const lr = Math.max(w, h) * (0.26 + 0.08 * k);
        const lobe = ctx.createRadialGradient(lx, ly, 0, lx, ly, lr);
        if (k === 0) {
          lobe.addColorStop(0, e.unsafe ? 'rgba(255, 130, 72, 0.34)' : 'rgba(255, 72, 82, 0.34)');
          lobe.addColorStop(1, 'rgba(255, 72, 82, 0)');
        } else {
          lobe.addColorStop(0, 'rgba(22, 2, 6, 0.52)');
          lobe.addColorStop(1, 'rgba(22, 2, 6, 0)');
        }
        ctx.fillStyle = lobe;
        ctx.fillRect(x, baseY - 30, w, h + 40);
      }

      // Bottom scrim so white labels read cleanly
      const scrim = ctx.createLinearGradient(0, y + h * 0.48, 0, y + h);
      scrim.addColorStop(0, 'rgba(9, 5, 6, 0)');
      scrim.addColorStop(1, 'rgba(9, 5, 6, 0.68)');
      ctx.fillStyle = scrim;
      ctx.fillRect(x, y + h * 0.48, w, h * 0.52);
      ctx.restore();

      // Backlit glowing meniscus lip (#ff5a52 / #ff9b8e)
      ctx.beginPath();
      ctx.moveTo(wavePts[0].x, wavePts[0].y);
      for (let i = 1; i < wavePts.length; i++) ctx.lineTo(wavePts[i].x, wavePts[i].y);
      ctx.strokeStyle = e.unsafe ? 'rgba(255, 165, 102, 0.7)' : 'rgba(255, 90, 82, 0.72)';
      ctx.lineWidth = isHover ? 4.4 : 3.2;
      ctx.stroke();

      ctx.strokeStyle = isHover ? 'rgba(255, 224, 218, 0.92)' : 'rgba(255, 155, 142, 0.85)';
      ctx.lineWidth = 1.4;
      ctx.stroke();

      // Typography inside larger vessels (strictly fitted with ellipsis)
      function fitText(text, maxW) {
        if (ctx.measureText(text).width <= maxW) return text;
        let s = text;
        while (s.length > 1 && ctx.measureText(s + '…').width > maxW) s = s.slice(0, -1);
        return s + '…';
      }

      if (w > 92 && h > 66) {
        const innerMax = w - 24;
        ctx.fillStyle = e.unsafe ? '#ffd2a8' : 'rgba(244, 234, 228, 0.92)';
        ctx.font = e.unsafe ? '600 11px "IBM Plex Mono", monospace' : '600 12.5px "Instrument Sans", system-ui, sans-serif';
        const dispLabel = e.unsafe ? 'evil_escape.txt' : e.label;
        ctx.fillText(fitText(dispLabel, innerMax), x + 12, y + h - 34);

        ctx.fillStyle = '#ffffff';
        ctx.font = '700 21px "Newsreader", "New York", Georgia, serif';
        ctx.fillText(fitText(e.raw, innerMax), x + 12, y + h - 11);

        const sizeW = ctx.measureText(e.raw).width;
        if (w > sizeW + 96) {
          ctx.fillStyle = 'rgba(244, 234, 228, 0.72)';
          ctx.font = '500 11px "IBM Plex Mono", monospace';
          ctx.fillText(`${e.saved} saved`, x + 20 + sizeW, y + h - 13);
        }
      } else if (w > 34 && h > 34) {
        // Draw crisp vector warning triangle inside narrow Zip-Slip vessel
        const cx = x + w * 0.5;
        const cy = y + h * 0.5;
        ctx.strokeStyle = '#ffbe80';
        ctx.lineWidth = 1.6;
        ctx.lineJoin = 'round';
        ctx.beginPath();
        ctx.moveTo(cx, cy - 8);
        ctx.lineTo(cx + 9, cy + 7);
        ctx.lineTo(cx - 9, cy + 7);
        ctx.closePath();
        ctx.stroke();
        ctx.fillStyle = '#ffbe80';
        ctx.fillRect(cx - 1, cy - 2, 2, 4.5);
        ctx.fillRect(cx - 1, cy + 4, 2, 1.8);
      }

      ctx.restore();

      // Crisp vessel border (solid white selected, warm rose hover, dashed amber Zip-Slip)
      ctx.save();
      roundRectPath(x + 0.5, y + 0.5, w - 1, h - 1, radius);
      if (e.unsafe && !isSel) {
        ctx.setLineDash([5, 4]);
        ctx.strokeStyle = isHover ? '#ffb066' : '#f08a3b';
        ctx.lineWidth = 1.6;
      } else if (isSel) {
        ctx.strokeStyle = '#f8f1ec';
        ctx.lineWidth = 2.0;
      } else if (isHover) {
        ctx.strokeStyle = '#ff9b8e';
        ctx.lineWidth = 1.5;
      } else {
        ctx.strokeStyle = 'rgba(244, 234, 228, 0.14)';
        ctx.lineWidth = 1.0;
      }
      ctx.stroke();
      ctx.restore();
    }

    function renderTank(dt) {
      if (drainTarget < drainLevel) {
        drainLevel = Math.max(drainTarget, drainLevel - dt * 1.45);
        if (drainLevel <= 0.08 && refilling) {
          drainTarget = 1.0;
          refilling = false;
        }
      } else if (drainTarget > drainLevel) {
        drainLevel = Math.min(drainTarget, drainLevel + dt * 0.92);
      }

      ctx.fillStyle = '#090607';
      ctx.fillRect(0, 0, tankW, tankH);
      for (const e of ENTRIES) drawTile(e, tankTime);
    }

    resizeTank();
    new ResizeObserver(() => {
      resizeTank();
      renderTank(0);
    }).observe(tankCanvas);

    updateReadout(ENTRIES.find((e) => e.id === selectedId));

    tankCanvas.addEventListener('pointermove', (ev) => {
      const rect = tankCanvas.getBoundingClientRect();
      const px = ev.clientX - rect.left;
      const py = ev.clientY - rect.top;
      if (pointer.prevX > -500) {
        pointer.vx = Math.max(-1.6, Math.min(1.6, pointer.vx * 0.65 + ((px - pointer.prevX) / 24) * 0.35));
      }
      pointer.prevX = px;
      pointer.x = px;
      pointer.y = py;
      const hit = hitTest(px, py);
      hoveredId = hit ? hit.id : null;
      if (hit) updateReadout(hit);
      if (reducedMotion) renderTank(0);
    });

    tankCanvas.addEventListener('pointerleave', () => {
      hoveredId = null;
      pointer.prevX = -999;
      pointer.vx = 0;
      updateReadout(ENTRIES.find((e) => e.id === selectedId));
      if (reducedMotion) renderTank(0);
    });

    tankCanvas.addEventListener('click', (ev) => {
      const rect = tankCanvas.getBoundingClientRect();
      const hit = hitTest(ev.clientX - rect.left, ev.clientY - rect.top);
      if (hit) {
        selectedId = hit.id;
        updateReadout(hit);
        if (reducedMotion) renderTank(0);
      }
    });

    if (tankDrainBtn) {
      tankDrainBtn.addEventListener('click', () => {
        if (reducedMotion) {
          drainLevel = drainLevel > 0.5 ? 0.14 : 1.0;
          drainTarget = drainLevel;
          renderTank(0);
          return;
        }
        drainTarget = 0.06;
        refilling = true;
      });
    }

    if (reducedMotion) {
      renderTank(0);
    } else {
      let lastTs = performance.now();
      let tankRaf = 0;
      const tIO = new IntersectionObserver(
        (entries) => {
          tankVisible = entries[0]?.isIntersecting ?? true;
          if (tankVisible && !tankRaf) {
            lastTs = performance.now();
            tankRaf = requestAnimationFrame(loop);
          }
        },
        { threshold: 0.01 }
      );
      tIO.observe(tankCanvas);

      function loop(ts) {
        if (!tankVisible || document.hidden) {
          tankRaf = 0;
          return;
        }
        const dt = Math.min(0.05, Math.max(0.001, (ts - lastTs) / 1000));
        lastTs = ts;
        tankTime += dt;
        pointer.vx *= Math.exp(-dt * 5.0);
        renderTank(dt);
        tankRaf = requestAnimationFrame(loop);
      }
      tankRaf = requestAnimationFrame(loop);
    }
  }

  /* ---------- Format Matrix Filters ---------- */
  const filterBtns = document.querySelectorAll('[data-filter]');
  const fmtRows = document.querySelectorAll('#fmt-tbody tr');

  filterBtns.forEach((btn) => {
    btn.addEventListener('click', () => {
      const f = btn.getAttribute('data-filter');
      filterBtns.forEach((b) => b.setAttribute('aria-selected', String(b === btn)));
      fmtRows.forEach((row) => {
        if (f === 'all') {
          row.hidden = false;
        } else {
          const tags = (row.getAttribute('data-tags') || '').split(/\s+/);
          row.hidden = !tags.includes(f);
        }
      });
    });
  });

  /* ---------- CLI Terminal Switcher ---------- */
  const CLI_SNIPPETS = {
    compress: {
      raw: `printf '%s\\n' "$SECRET" | bld compress -f zip --aes256 --password-stdin --verify -o out.zip ./src`,
      html: `<span class="tk-c"># WinZip AE-2 AES-256 — password via stdin, never argv</span>
<span class="tk-p">$ </span>printf <span class="tk-str">'%s\\n'</span> <span class="tk-str">"$SECRET"</span> | <span class="tk-cmd">bld compress</span> <span class="tk-flag">-f zip --aes256</span> \\
    <span class="tk-flag">--password-stdin --verify -o</span> out.zip ./src
<span class="tk-out">ok: out.zip · 132 MB · AE-2 AES-256 · verified (exit 0)</span>`,
    },
    extract: {
      raw: `bld extract out.zip -o ./out --select src/main.blood --password-stdin`,
      html: `<span class="tk-c"># Selective extraction guarded by O_NOFOLLOW + Zip Slip check</span>
<span class="tk-p">$ </span><span class="tk-cmd">bld extract</span> out.zip <span class="tk-flag">-o</span> ./out <span class="tk-flag">--select</span> src/main.blood <span class="tk-flag">--password-stdin</span>
<span class="tk-out">ok: extracted 1 entry (2.9 KB) · 2 unsafe traversal entries blocked</span>`,
    },
    list: {
      raw: `bld list mixed_browse.zip --json`,
      html: `<span class="tk-c"># Machine-readable NDJSON / JSON listing for scripts and CI</span>
<span class="tk-p">$ </span><span class="tk-cmd">bld list</span> mixed_browse.zip <span class="tk-flag">--json</span>
<span class="tk-out">{</span><span class="tk-str">"path"</span>:<span class="tk-str">"src/main.blood"</span>,<span class="tk-str">"size"</span>:2969,<span class="tk-str">"packed"</span>:64,<span class="tk-str">"unsafe"</span>:false<span class="tk-out">}</span>
<span class="tk-out">{</span><span class="tk-str">"path"</span>:<span class="tk-str">"../evil_escape.txt"</span>,<span class="tk-str">"size"</span>:150,<span class="tk-str">"packed"</span>:19,<span class="tk-str">"unsafe"</span>:true<span class="tk-out">}</span>`,
    },
    split: {
      raw: `bld compress -f tar --split 10MB -o backup.tar ./folder && bld rejoin backup.tar.001 -o backup.tar`,
      html: `<span class="tk-c"># 256 KB streaming raw byte-split volumes (.001, .002, …)</span>
<span class="tk-p">$ </span><span class="tk-cmd">bld compress</span> <span class="tk-flag">-f tar --split 10MB -o</span> backup.tar ./folder
<span class="tk-out">ok: backup.tar.001 .. backup.tar.014 flushed</span>
<span class="tk-p">$ </span><span class="tk-cmd">bld rejoin</span> backup.tar.001 <span class="tk-flag">-o</span> backup.tar
<span class="tk-out">ok: rejoined 14 parts into backup.tar (exit 0)</span>`,
    },
  };

  const termTabs = document.querySelectorAll('[data-cmd]');
  const termCode = document.getElementById('term-code');
  const termCopyBtn = document.getElementById('term-copy-btn');
  let activeCmd = 'compress';

  function renderCliTab(key) {
    const snip = CLI_SNIPPETS[key];
    if (!snip || !termCode) return;
    activeCmd = key;
    termCode.innerHTML = snip.html;
  }

  renderCliTab('compress');
  termTabs.forEach((tab) => {
    tab.addEventListener('click', () => {
      termTabs.forEach((t) => t.setAttribute('aria-selected', String(t === tab)));
      renderCliTab(tab.getAttribute('data-cmd'));
    });
  });

  if (termCopyBtn) {
    let tReset = 0;
    termCopyBtn.addEventListener('click', async () => {
      const snip = CLI_SNIPPETS[activeCmd];
      if (!snip) return;
      const ok = await copyText(snip.raw);
      if (!ok) return;
      termCopyBtn.setAttribute('data-copied', 'true');
      termCopyBtn.textContent = 'copied';
      clearTimeout(tReset);
      tReset = setTimeout(() => {
        termCopyBtn.removeAttribute('data-copied');
        termCopyBtn.textContent = 'copy';
      }, 1500);
    });
  }
})();
