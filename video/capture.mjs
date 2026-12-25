#!/usr/bin/env node
// Zero-dependency deterministic frame-by-frame WebGL2 + DOM capture via CDP.
// Uses Node 26 native WebSocket + chrome-headless-shell + ffmpeg pipe.
//
// Modes:
//   node video/capture.mjs --stills 0,0.8,2.0,4.5,... --cols 4 --out scratch/sheet.png
//   node video/capture.mjs --render --fps 60 --duration 24 --out scratch/raw.mp4
//   node video/capture.mjs --frame 0 --out public/assets/launch-poster.jpg

import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { setTimeout as sleep } from 'node:timers/promises';

const CHROME_CANDIDATES = [
  '/Users/swap/.cache/puppeteer/chrome-headless-shell/mac_arm-160.0.8195.19/chrome-headless-shell-mac-arm64/chrome-headless-shell',
  '/Users/swap/.cache/puppeteer/chrome/mac_arm-160.0.8195.19/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
];

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff2': 'font/woff2',
};

const SCREENSHOT_DIR = '/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e';
const ICON_PATH = '/Users/swap/Developer/bld/public/assets/icon.png';

function parseArgs(argv) {
  const args = {};
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const k = a.slice(2);
      const next = argv[i + 1];
      if (!next || next.startsWith('--')) args[k] = true;
      else { args[k] = next; i++; }
    }
  }
  return args;
}

function findChrome() {
  for (const p of CHROME_CANDIDATES) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error('No headless Chromium/Chrome binary found.');
}

function startStaticServer(rootDir) {
  return new Promise((resolve) => {
    const server = http.createServer((req, res) => {
      const urlPath = decodeURIComponent((req.url || '/').split('?')[0]);
      let filePath;
      if (urlPath.startsWith('/shots/')) {
        filePath = path.join(SCREENSHOT_DIR, path.basename(urlPath));
      } else if (urlPath === '/assets/icon.png') {
        filePath = ICON_PATH;
      } else if (urlPath.startsWith('/fonts/')) {
        filePath = path.join('/System/Library/Fonts', path.basename(urlPath));
      } else {
        const rel = urlPath === '/' ? 'index.html' : urlPath.replace(/^\/+/, '');
        filePath = path.join(rootDir, rel);
      }
      if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
        res.writeHead(404);
        res.end('Not found: ' + urlPath);
        return;
      }
      const ext = path.extname(filePath).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream', 'Cache-Control': 'no-cache' });
      fs.createReadStream(filePath).pipe(res);
    });
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ server, port: addr.port });
    });
  });
}

class CDP {
  constructor(wsUrl) {
    this.ws = new WebSocket(wsUrl);
    this.nextId = 1;
    this.pending = new Map();
    this.ready = new Promise((res, rej) => {
      this.ws.addEventListener('open', res, { once: true });
      this.ws.addEventListener('error', rej, { once: true });
    });
    this.ws.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(JSON.stringify(msg.error)));
        else resolve(msg.result);
      } else if (msg.method === 'Runtime.consoleAPICalled') {
        const txt = (msg.params.args || []).map((a) => a.value ?? a.description ?? '').join(' ');
        if (msg.params.type === 'error' || msg.params.type === 'warning') {
          process.stderr.write(`[browser:${msg.params.type}] ${txt}\n`);
        }
      } else if (msg.method === 'Runtime.exceptionThrown') {
        process.stderr.write(`[browser:exception] ${msg.params.exceptionDetails?.text || ''} ${msg.params.exceptionDetails?.exception?.description || ''}\n`);
      }
    });
  }
  async send(method, params = {}) {
    await this.ready;
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  close() {
    try { this.ws.close(); } catch {}
  }
}

async function launchChrome(chromePath, port, width, height) {
  const userDataDir = `/tmp/bld-chrome-cdp-${process.pid}`;
  fs.mkdirSync(userDataDir, { recursive: true });
  const isShell = chromePath.includes('headless-shell');
  const flags = [
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${userDataDir}`,
    `--window-size=${width},${height}`,
    '--no-sandbox',
    '--disable-setuid-sandbox',
    '--disable-dev-shm-usage',
    '--disable-gpu-sandbox',
    '--enable-webgl',
    '--enable-webgl2',
    '--ignore-gpu-blocklist',
    '--use-gl=angle',
    '--use-angle=metal',
    '--enable-unsafe-swiftshader',
    '--disable-background-timer-throttling',
    '--disable-renderer-backgrounding',
    '--disable-backgrounding-occluded-windows',
    '--hide-scrollbars',
    '--mute-audio',
    '--no-first-run',
    'about:blank',
  ];
  if (!isShell) flags.unshift('--headless=new');
  const proc = spawn(chromePath, flags, { stdio: ['ignore', 'ignore', 'pipe'] });
  proc.stderr.on('data', () => {}); // suppress noisy gpu logs
  const deadline = Date.now() + 15000;
  let wsUrl = null;
  while (Date.now() < deadline) {
    try {
      const r = await fetch(`http://127.0.0.1:${port}/json/list`);
      if (r.ok) {
        const list = await r.json();
        const page = list.find((t) => t.type === 'page') || list[0];
        if (page && page.webSocketDebuggerUrl) {
          wsUrl = page.webSocketDebuggerUrl;
          break;
        }
      }
    } catch {}
    await sleep(100);
  }
  if (!wsUrl) {
    proc.kill('SIGKILL');
    throw new Error('Failed to connect to Chrome CDP.');
  }
  return { proc, wsUrl, userDataDir };
}

async function run() {
  const args = parseArgs(process.argv);
  const rootDir = path.resolve(args.dir || '/Users/swap/Developer/bld/video');
  const width = parseInt(args.width || '1920', 10);
  const height = parseInt(args.height || '1080', 10);
  const fps = parseFloat(args.fps || '60');
  const { server, port: httpPort } = await startStaticServer(rootDir);
  const cdpPort = 9300 + Math.floor(Math.random() * 500);
  const chromePath = findChrome();
  const { proc, wsUrl, userDataDir } = await launchChrome(chromePath, cdpPort, width, height);
  const cdp = new CDP(wsUrl);

  try {
    await cdp.send('Page.enable');
    await cdp.send('Runtime.enable');
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width,
      height,
      deviceScaleFactor: 1,
      mobile: false,
      screenWidth: width,
      screenHeight: height,
    });

    const pageUrl = `http://127.0.0.1:${httpPort}/${args.page || 'index.html'}`;
    await cdp.send('Page.navigate', { url: pageUrl });

    // Wait for window.__BLD_READY__ === true
    const readyDeadline = Date.now() + 25000;
    let glInfo = '';
    while (Date.now() < readyDeadline) {
      const res = await cdp.send('Runtime.evaluate', {
        expression: `(() => ({ ready: !!window.__BLD_READY__, gl: window.__BLD_GL_INFO__ || '', dur: window.__BLD_DURATION__ || 24, err: window.__BLD_ERR__ || '' }))()`,
        returnByValue: true,
      });
      const v = res.result.value;
      if (v.err) throw new Error('Page error: ' + v.err);
      if (v.ready) {
        glInfo = v.gl;
        if (!args.duration) args.duration = String(v.dur);
        break;
      }
      await sleep(100);
    }
    console.error(`[capture] Ready (${width}x${height}), GL: ${glInfo}, duration: ${args.duration}s`);

    async function renderAndGrab(t, format = 'png', quality = 95, debugLabel = '') {
      await cdp.send('Runtime.evaluate', {
        expression: `new Promise(res => { window.__BLD_DEBUG_LABEL__ = ${JSON.stringify(debugLabel)}; window.renderAt(${t}); requestAnimationFrame(() => res(true)); })`,
        awaitPromise: true,
        returnByValue: true,
      });
      const { data } = await cdp.send('Page.captureScreenshot', {
        format,
        ...(format === 'jpeg' ? { quality } : {}),
        fromSurface: true,
        captureBeyondViewport: false,
      });
      return Buffer.from(data, 'base64');
    }

    if (args.frame !== undefined) {
      const t = parseFloat(args.frame);
      const outPath = path.resolve(args.out);
      const isJpg = /\.(jpe?g)$/i.test(outPath);
      const buf = await renderAndGrab(t, isJpg ? 'jpeg' : 'png', isJpg ? 93 : undefined);
      fs.mkdirSync(path.dirname(outPath), { recursive: true });
      fs.writeFileSync(outPath, buf);
      console.error(`[capture] Saved frame t=${t}s -> ${outPath} (${(buf.length / 1024).toFixed(1)} KB)`);
    } else if (args.stills) {
      const times = String(args.stills).split(',').map((s) => parseFloat(s.trim())).filter((n) => !Number.isNaN(n));
      const cols = parseInt(args.cols || '4', 10);
      const outDir = path.join(path.dirname(path.resolve(args.out)), '_stills_tmp');
      fs.mkdirSync(outDir, { recursive: true });
      // Clear old
      for (const f of fs.readdirSync(outDir)) fs.unlinkSync(path.join(outDir, f));
      for (let i = 0; i < times.length; i++) {
        const t = times[i];
        const buf = await renderAndGrab(t, 'png', 95, `t=${t.toFixed(2)}s`);
        const fp = path.join(outDir, `f_${String(i).padStart(3, '0')}.png`);
        fs.writeFileSync(fp, buf);
        process.stderr.write(`[stills] ${i + 1}/${times.length} t=${t.toFixed(2)}s\n`);
      }
      // Tile into contact sheet with ffmpeg xstack (labels rendered cleanly in-page)
      const rows = Math.ceil(times.length / cols);
      const tileW = 640;
      const tileH = Math.round((tileW * height) / width);
      const outPath = path.resolve(args.out);
      fs.mkdirSync(path.dirname(outPath), { recursive: true });
      const ffArgs = ['-y', '-loglevel', 'error'];
      for (let i = 0; i < times.length; i++) {
        ffArgs.push('-i', path.join(outDir, `f_${String(i).padStart(3, '0')}.png`));
      }
      const filters = [];
      for (let i = 0; i < times.length; i++) {
        filters.push(`[${i}:v]scale=${tileW}:${tileH}:flags=lanczos[v${i}]`);
      }
      const stackInputs = times.map((_, i) => `[v${i}]`).join('');
      filters.push(`${stackInputs}xstack=inputs=${times.length}:layout=${times.map((_, i) => `${(i % cols) * tileW}_${Math.floor(i / cols) * tileH}`).join('|')}:fill=0x090708[out]`);
      ffArgs.push('-filter_complex', filters.join(';'), '-map', '[out]', '-frames:v', '1', outPath);
      await new Promise((res, rej) => {
        const ff = spawn('ffmpeg', ffArgs, { stdio: 'inherit' });
        ff.on('exit', (code) => code === 0 ? res() : rej(new Error('ffmpeg sheet failed ' + code)));
      });
      console.error(`[capture] Contact sheet (${cols}x${rows}, ${times.length} stills) -> ${outPath}`);
    } else if (args.render) {
      const duration = parseFloat(args.duration);
      const totalFrames = Math.round(duration * fps);
      const outPath = path.resolve(args.out);
      fs.mkdirSync(path.dirname(outPath), { recursive: true });
      const format = args.lossless ? 'png' : 'jpeg';
      const codecIn = format === 'png' ? 'png' : 'mjpeg';
      const crf = args.crf || '16';
      const ffArgs = [
        '-y', '-loglevel', 'warning',
        '-f', 'image2pipe',
        '-vcodec', codecIn,
        '-r', String(fps),
        '-i', '-',
        '-c:v', 'libx264',
        '-preset', args.preset || 'medium',
        '-crf', String(crf),
        '-pix_fmt', 'yuv420p',
        '-movflags', '+faststart',
        '-color_primaries', 'bt709',
        '-color_trc', 'bt709',
        '-colorspace', 'bt709',
        outPath,
      ];
      const ff = spawn('ffmpeg', ffArgs, { stdio: ['pipe', 'inherit', 'inherit'] });
      const startMs = Date.now();
      for (let i = 0; i < totalFrames; i++) {
        const t = i / fps;
        const buf = await renderAndGrab(t, format, 96);
        const ok = ff.stdin.write(buf);
        if (!ok) await new Promise((r) => ff.stdin.once('drain', r));
        if ((i + 1) % 60 === 0 || i === 0 || i === totalFrames - 1) {
          const el = (Date.now() - startMs) / 1000;
          const rate = (i + 1) / Math.max(el, 0.001);
          const eta = (totalFrames - i - 1) / Math.max(rate, 0.001);
          process.stderr.write(`[render] ${i + 1}/${totalFrames} (t=${t.toFixed(2)}s) | ${rate.toFixed(1)} fps | ETA ${eta.toFixed(0)}s\n`);
        }
      }
      ff.stdin.end();
      await new Promise((res, rej) => ff.on('exit', (c) => c === 0 ? res() : rej(new Error('ffmpeg encode failed ' + c))));
      console.error(`[capture] Done -> ${outPath} (${(fs.statSync(outPath).size / (1024 * 1024)).toFixed(2)} MB)`);
    } else {
      throw new Error('Specify --stills, --frame, or --render');
    }
  } finally {
    cdp.close();
    proc.kill('SIGKILL');
    server.close();
    try { fs.rmSync(userDataDir, { recursive: true, force: true }); } catch {}
  }
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
