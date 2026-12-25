---
videomd: 1
source:
  path: /Users/swap/Downloads/kx5jxUhbpRgd9bLD.mp4
  duration_s: 26.000
  resolution: 1920x1080
  aspect_ratio: "16:9"
  fps: 30.0
  frames: 780
  codec: h264 (High@L5.0, yuv420p, bt709) @ 4.73 Mbps
  audio: aac-lc 48000 Hz stereo @ 128 kbps
  size_bytes: 15827456
  encoder_muxer: Lavf62.12.102 / X-Qaptuur muxer
made_mix:
  code_template_shader_render: 0.92
  title_cards_glow_serif: 0.20 # intro 1.67s + outro 3.67s = 5.34s (20.5%)
  app_ui_live_motion: 0.795    # 20.66s (79.5%) continuous spatial UI + Metal shader
  live_action: 0.0
  ai_video: 0.0
  voiceover: 0.0
audio_summary:
  bpm: 120
  bars: 13
  time_signature: "4/4"
  loudness_integrated_lufs: -17.2
  loudness_range_lu: 2.9
  true_peak_est_dbfs: -1.6
  stereo_correlation: 0.963
  voiceover: false
confidence: high (direct forensic inspection)
readers:
  - video-reveng (ffmpeg + pure-Python DSP + visual inspection of 1fps/2fps/10fps/15fps contact sheets & full-res keyframes)
methodology: https://github.com/JuneYaooo/rea-video (VIDEO.md + SKILL.md forensic protocol)
---

# Leech Launch Video — Reverse Engineering & `bld` Remake Blueprint

> **Methodology Note:** Following [`JuneYaooo/rea-video`](https://github.com/JuneYaooo/rea-video)'s `SKILL.md` / `VIDEO.md` layered forensic workflow. Because system Python 3.13 lacked `rea-video`'s optional CV/audio wheels (`cv2`, `numpy`, `scipy`, `librosa`, `PIL`), the full forensic pipeline was executed directly with `ffmpeg` (`ffprobe`, `scdet`, `showinfo`, `ebur128`, `volumedetect`, `silencedetect`, tile contact sheets at `1 fps`, `2 fps`, `10 fps`, `15 fps`), pure-Python stdlib DSP (all-780-frame RGB MAD curve, 2048-pt radix-2 FFT spectral bands, spectral-flux onset detection, BPM autocorrelation, chroma/key profiling, stereo correlation, pixel RGB palette sampling), and direct visual inspection of every contact sheet and full-resolution keyframe.

---

## 1. Executive Verdict (`VIDEO.md` Overview)

- **One-line verdict:** A **26.00 s**, **120 BPM** (13-bar), zero-voiceover **pure code/Metal-shader product film** for **Leech** (`cyriltovena/leech`, built in Blood). It achieves high kinetic momentum using **only 2 hard cuts** (`1.667 s`, `22.333 s`) bookending **one continuous spatial UI canvas** driven by 8 punctuated camera/state moves and 8 calm reading holds (`1.07–3.63 s` each).
- **Non-black Frame 0:** Frame `0` (`0.000 s`) opens directly on the full glowing crimson `LEECH` / `BUILT WITH BLOOD` / `macOS` title card on top of a hard `Bar 01.1` sub-bass kick — zero fade-in from black, instant thumbnail punch.
- **No visible mouse cursor:** Zero OS pointer arrows or screen-capture chrome anywhere in the 26 seconds. Selections, filter switches, liquid rises, and 3D unfolds trigger programmatically with crisp highlight rings, springs, and edge halos, giving it a theatrical "living instrument" feel rather than a screen recording.
- **Why it hits so hard:** Every major visual climax is locked to a **120 BPM bar downbeat or post-pocket-drop slam** — most notably the **full-beat silence pocket at `11.50 s` (`Bar 06.4`)** before the filled blood tank reveal, the **`18.00 s` (`Bar 10.1`) peak kick** unfolding the 3-layer isometric 3D cutaway stack, and the **`19.50 s` (`Bar 10.4`) pocket drop** before the `20.00 s` slam hold.

---

## 2. Technical Forensics & Design DNA

### 2.1 Container, Video & Audio Specs

| Property | Measured Value |
| :--- | :--- |
| Duration | `26.000 s` (`780` frames exact, `13` bars @ `120 BPM`) |
| Resolution / Aspect | `1920 × 1080` (`16:9` SAR `1:1`, progressive) |
| Frame Rate | `30.00 fps` (`r_frame_rate = avg_frame_rate = 30/1`) |
| Video Codec | H.264 High (`avc1.640032`, `yuv420p`, `bt709`, `4.73 Mbps`) |
| Audio Codec | AAC-LC `48,000 Hz`, 2 ch stereo (`128 kbps`, `1,248,000` samples) |
| Loudness / Range | **`-17.2 LUFS`** integrated · `LRA 2.9 LU` (`-18.8` to `-15.9 LUFS`) · mean `-17.6 dBFS` · max peak **`-1.6 dBFS`** |
| Stereo Width | Correlation **`0.963`** (very focused near-mono center mix; almost no wide stereo ambience — **upgrade opportunity for `bld`!**) |
| Trailing Silence | `25.555 s – 26.000 s` (`0.445 s` tail decay) |
| Hard Cuts | `2` (`f050 / 1.667 s`, `f670 / 22.333 s`) → **`4.6 cuts/min`** (feels faster due to `8` continuous zoom/state moves → `~18` visual beats/min) |

### 2.2 Sampled Color Palette (Direct Frame Probes)

| Role | Title Card (`0.5 s` / `24.5 s`) | App Treemap (`6.5 s`) | Blood Tank (`13.0 s`) | 3D Cutaway (`19.0 s`) |
| :--- | :--- | :--- | :--- | :--- |
| Outer Void / Canvas | `#010103` → `#060004` | `#080008` / `#0b0809` | `#080008` | `#080008` |
| Radial Ambient Glow | `#100000` → `#480000` | `#181010` / `#201818` | `#380008` / `#400008` | `#181010` |
| Elevated Card / Rail | — | `#181018` / `#201818` | `#101010` | `#101010` |
| Primary Crimson Body | `#eb3a29` / `#f43e2a` | `#be2531` | `#d4192a` | `#ec283a` |
| Highlight / Crest / Rim | **`#ff4e35`** (`p95 #ff4f34`) | `#ee484a` (`pk #fc6161`) | `#ff3840` (`pk #f96157`) | `#fb5852` (`pk #fd6365`, `#f07868`) |
| Ink (Primary Typography) | Crimson glow fill | Warm bone `#f4eae4` | Warm bone `#f4eae4` | Warm bone `#f4eae4` |

**Palette ratio:** ~`78–82%` obsidian/warm-black void & dark glass tiles, ~`15–18%` liquid crimson/vermilion highlights, ~`3–4%` bone-white serif/UI ink. Zero neon green, zero pure `#ffffff` slabs, zero cyan/blue UI accents. Subtle red film/dust embers float in the black perimeter around the title cards.

### 2.3 Typography, Overlays & Packaging Layer

- **Zero post-production subtitles, lower thirds, or marketing captions.** Every word shown inside `1.67–22.33 s` is native application UI (diegetic typography!).
- **Title Card Typography (`0.00–1.67 s`, `22.33–26.00 s`):**
  - Wordmark: `LEECH` — high-contrast editorial **serif** in all-caps (`New York` / `Times`/`Didone`-adjacent flared serif), glowing crimson fill (`#ff4e35` peak) with soft ~`18–28 px` Gaussian bloom halo.
  - Rule: Thin horizontal glowing crimson hairline directly beneath the wordmark (`~1–2 px` core + soft glow).
  - Subtitle: `BUILT WITH BLOOD` — wide-tracked uppercase sans/grotesque (`~+0.35 em`), smaller size, glowing crimson.
  - Platform badge: `macOS` — small subtle lowercase sans centered below, lowest opacity.
- **App UI Typography (`1.67–22.33 s`):**
  - Wordmark + hero byte totals (`327.4 GB`, `166.9 GB`, `1.1 GB`, `186.4 GB`, `328.0 GB`): **`New York` Display Serif**.
  - Controls, breadcrumbs, category pills, checklist rows: macOS **SF Pro** with tabular numerals (`monospacedDigit`).
  - Tiny status/breadcrumb hints: clean crisp sans at calibrated alpha tiers of bone `#f4eae4`.

### 2.4 Audio Forensics (120 BPM · 13 Bars · Instrumental)

- **BPM Autocorrelation Winner:** **`120 BPM`** (`score = 5919.24`, decisively beating `121 BPM = 4870.81` and `60 BPM = 4388.51`). Every quarter note = **`0.500 s`**, every bar = **`2.000 s`**.
- **Harmonic / Tonal Center:** Dark brooding sub-bass centered around **`D1–F1` (`37–47 Hz`)**, shifting tension subtly across sections (`D` intro → `F#/F` scan/treemap → `D#/A#` blood tank → `D/F/A` review → `C#` 3D stack tension → `D` outro resolve).
- **Arrangement & Drum Pattern (No Vocals):**
  - **Bars 1–2 (`0.00–4.00 s`):** Minimal heartbeat sub-kick on beats `1` and `3` (`0.0, 1.0, 2.0, 3.0 s`), muffled low-pass texture, tension breath on `3.50 s` (`-37.8 dB`).
  - **Bar 3 (`4.00–6.00 s`):** Build kick (`4.0 s`), high-ZCR snare/hat pickup (`4.5 s`), then **FULL DROP at `5.00 s` (`Bar 03.3`, `pk 0.799`)** introducing driving 8th-note hi-hats (`5.48, 5.74, 5.98, 6.24, 6.48...` = exact `250 ms` 8th-note grid!).
  - **Bars 4–6 (`6.00–11.50 s`):** Relentless four-on-the-floor pulse + shimmering dark hats + crisp filtered mechanical clicks synced to UI moves (`8.00 s`, `10.00 s`).
  - **Signature Pocket Drop #1 (`11.50–12.00 s`, `Bar 06.4`):** Sudden **1-beat silence** (`-35.9 dB`, `rms 0.026`) right as the `go-build` blood tank starts surging to fill the frame!
  - **Bars 7–10 (`12.00–19.50 s`):** Heavy half/full-beat sub slams (`13.00 s pk 0.812`, `14.00 s pk 0.819`, **`18.00 s pk 0.823`** — the loudest hit of the entire video, directly on the 3D isometric stack unfold!).
  - **Signature Pocket Drop #2 (`19.50–20.00 s`, `Bar 10.4`):** Sudden **1-beat silence** (`-35.9 dB`, `rms 0.025`) before the `20.00 s` slam (`pk 0.803`) cementing the 3D cutaway hold.
  - **Bars 11–12 (`20.00–24.00 s`):** Driving resolve into **`22.00 s` (`Bar 12.1`)** outro impact (`22.33 s` title cut), then Pocket Drop #3 (`23.50 s`, `-36.4 dB`).
  - **Bar 13 (`24.00–26.00 s`):** Decaying heartbeat sub-thump fading smoothly into silence at `25.555 s`.
- **Voiceover:** None detected (zero speech-band formant envelopes; pure sub-bass/percussive/dark-synth trailer bed).

### 2.5 Exact Motion vs. Hold Rhythm Curve (30 fps All-Frame MAD)

```text
0.00s -  1.67s  HOLD  (1.67s)  Title Card "LEECH / BUILT WITH BLOOD / macOS"
1.67s -  6.10s  MOVE  (4.43s)  Live treemap scan zoom-out & tile hydration
6.10s -  7.63s  HOLD  (1.53s)  Full treemap hero read (327.4 GB)
7.63s -  8.77s  MOVE  (1.13s)  Camera push-in / crop to node_modules + sidebar
8.77s -  9.83s  HOLD  (1.07s)  node_modules detail read (1.1 GB)
9.83s - 10.23s  MOVE  (0.40s)  Instant filter snap ("Go caches" checked → mod 10.8 GB)
10.23s - 11.33s HOLD  (1.10s)  2-selected state read (Go caches + sidebar)
11.43s - 12.20s MOVE  (0.77s)  Zoom-out + marbled blood liquid fill rise (go-build 166.9 GB)
12.20s - 14.27s HOLD  (2.07s)  Blood tank caustic simmer hold (186.4 GB)
14.33s - 15.03s MOVE  (0.70s)  Camera pull-out + sidebar scroll to bulk checklist
15.03s - 16.23s HOLD  (1.20s)  Checklist multi-select read (189.8 GB -> 210.3 GB)
16.23s - 16.77s MOVE  (0.53s)  Pan/zoom back out to full app + Review drawer
16.77s - 17.93s HOLD  (1.17s)  Review Cleanup read (328.0 GB, "Move 3 folders to Trash")
18.07s - 18.83s MOVE  (0.77s)  3D isometric 3-layer cutaway unfold + blood tube flow
18.83s - 22.33s HOLD  (3.50s)  Hero 3D stack hold (subtle internal blood flow shimmer)
22.33s - 26.00s HOLD  (3.67s)  Outro title return (subtitles fade in f671..f688)
```

Notice the golden rule: **every move is short (`0.40–1.13 s`) and punchy; every hold is `≥ 1.07 s`** so the human eye actually reads the UI numbers!

---

## 3. Shot-by-Shot Reverse Engineering Table (`VIDEO.md` Timeline)

| # | Time In–Out | Frames (`30 fps`) | Dur. | Shot Type | Visual Description & State | Motion Curve / Transition | Audio Cue (`120 BPM`) | `bld` Remake Translation |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **S01** | `0.00–1.67 s` | `f000–f049` | `1.67 s` | Title Card (Glow Serif) | Centered crimson glowing **`LEECH`** serif, horizontal neon-blood rule, wide-tracked **`BUILT WITH BLOOD`**, faint **`macOS`** below over `#010103` void with subtle crimson radial haze and sparse drifting red embers. | **Non-black Frame 0.** Static hero hold (`avg MAD 0.13`) with micro ember drift. Ends with **hard cut** at `f050` (`MAD 28.08`). | `Bar 01.1 (0.00 s)` sub-kick slam + `Bar 01.3 (1.00 s)` pulse; dark sub-bass `D1` drone. | Open **Frame 0** on glowing bone+crimson **`bld.`** serif + `"BUILT WITH BLOOD"` + `"macOS · arm64"` over live WebGL2 marbled blood haze. |
| **S02** | `1.67–6.10 s` | `f050–f182` | `4.43 s` | App UI + Shader Build | Rapidly populating squarified treemap of macOS folders (`Caches`, `build`, `Java builds`, `DerivedData`) lighting up crimson inside dark-glass tiles; counter rolls up (`145.1 → 274.8 → 325.3 → 327.8 GB`) with animated liquid droplet gauge top-right. | Fast progressive tile scale/hydrate + continuous camera zoom-out settling into full `1920×1080` app frame (`f182`). | `Bar 02.1 (2.00 s)` kick; breath dip `3.50 s`; **`Bar 03.3 (5.00 s)` FULL DROP** launches 8th-note hi-hat groove! | Drop files/folder into `w3_compress_empty.png` framed in 3D glass → **rising blood meniscus (`w5_fluid_rising.png`)** + rolling New York byte counter (`0 → 390 MB`). |
| **S03** | `6.10–7.63 s` | `f183–f228` | `1.53 s` | Hero Hold (Full App) | Full Leech window (`327.4 GB`), `go-build 166.9 GB` glowing crimson marbled tank dominates left; right sidebar shows `Cleanup / Worktrees 32`, `Categories` liquid bars, bulk list. | Calm reading hold (`avg MAD 0.17`); subtle caustic/specular shimmer only. | Driving 4/4 pulse + 8th-note hats (`Bars 4.1–4.4`). | Full `bld` **Leech Blood-Tank Treemap** (`w5_browse_map_leech.png`) or crisp `w5_browse_map_clean.png` wide read. |
| **S04** | `7.63–8.77 s` | `f229–f262` | `1.13 s` | Camera Push-In | Smooth dolly zoom into lower-left `node_modules` cluster while keeping the right sidebar (`Categories`) anchored/tracked in view (`1.1 GB` tile + `Go caches` bar). | Smooth eased 2D/2.5D scale+pan (`~1.13 s`, cubic/quartic ease-out). Notice `mad` peaks smoothly `15.8 → 17.0` at `7.8–8.0 s`! | **`Bar 05.1 (8.00 s)`** crisp sub hit + high click transient synced to mid-zoom. | Animated WebGL2 **camera glide** pushing into `bld` `List` view (`w3_browse_list.png`) highlighting **Zip Slip blocked** rows + `97.8%` crimson underlines. |
| **S05** | `8.77–9.83 s` | `f263–f294` | `1.07 s` | Detail Hold | Close-up on `node_modules 1.1 GB` marbled red tank + right `Categories` panel (`1 selected`). | Clean reading hold (`avg MAD 0.27`). | Beat-steady groove (`Bars 5.2–5.4`). | Hold on `w3_browse_list.png` highlighting `../evil_escape.txt` & `/etc/passwd_fake` blocked pills + `48.6% saved`. |
| **S06** | `9.83–10.23 s` | `f295–f306` | `0.40 s` | UI Filter Snap | Category `Go caches` toggles active (bright bone border + checkmark); treemap snaps/reflows from `node_modules 1.1 GB` to **`mod 10.8 GB`** flanked by massive `go-build` crimson wall (`2 selected`). | High-velocity spring reflow (`0.40 s`, peak `MAD 23.04` at `f295`). | Synchronized near **`Bar 06.1 (10.00 s)`** hit. | Crisp snap transition switching **`List → Map`** mode (`w3_browse_list.png` → `w5_browse_map_clean.png`) with animated `bld` cursor clicking the `Map` pill! |
| **S07** | `10.23–11.33 s` | `f307–f339` | `1.10 s` | Detail Hold | Clean hold on `2 selected` category bar with glowing white-bordered `Go caches` liquid bar. | Still reading hold (`avg MAD 0.22`). | Crisp hi-hat build into pocket drop (`11.00 s`). | Brief calm hold showing `w5_browse_map_clean.png` crisp marbled tiles before cursor enters. |
| **S08** | `11.43–12.20 s` | `f343–f365` | `0.77 s` | Hero Liquid Fill & Zoom-Out | Camera zooms back out to full frame as **`go-build 166.9 GB`** expands to ~65% of the entire screen, filled with churning domain-warped **marbled blood caustics** + undulating backlit meniscus wave + rising micro-bubbles (`186.4 GB`). | Viscous underdamped spring (`~0.77 s` — matches Leech `k=46, c=8`!) + `3`-mode shallow-water wave dispersion! | **SIGNATURE POCKET DROP #1 (`11.50 s`, `-35.9 dB` silence)** → slams back at `12.00 s (Bar 07.1)`! | **Signature cursor wake + marbled blood rise!** Animated cursor sweeps across `w5_browse_map_leech.png` stirring the meniscus → smash-rise into **`w5_fluid_celebrate.png`** (`132 MB · 24.3 s · 66.2% saved`)! |
| **S09** | `12.20–14.27 s` | `f366–f427` | `2.07 s` | Hero Hold (Blood Tank) | Mesmerizing 2-second hold on the massive glowing marbled blood tank (`166.9 GB` / `186.4 GB`), subtle organic internal current shimmer & slow rising micro-bubbles (`avg MAD 0.40`). | Live GPU shader idle simmer — zero jarring camera movement. | Heavy `Bar 07.3 (13.00 s, pk 0.812)` & `Bar 08.1 (14.00 s, pk 0.819)` sub slams! | **Hold on `w5_fluid_celebrate.png`!** Velvet marbled blood silk swirling slowly behind massive bone serif **`132 MB`** / **`24.3 s`**! |
| **S10** | `14.33–15.03 s` | `f430–f450` | `0.70 s` | Pull-Out / Scroll Pan | Dynamic zoom transition (`199.9 → 257.7 GB` transient mid-morph!) panning down into the right-hand bulk checkbox list (`Check folders for bulk cleanup`). | `0.70 s` eased pan+scale (`avg MAD 14.99`, peak `21.18` at `f439`). | Beat transition (`14.5–15.0 s`). | **Kinetic Benchmark Smash Card!** Horizontal/3D tilt whip transitioning into the live animated **`390 MB` Folder Benchmark Race** (`Keka 1:20.03` vs `bld 24.27 s`). |
| **S11** | `15.03–16.23 s` | `f451–f486` | `1.20 s` | Checklist Hold | Close-up on bulk checkboxes checking off `go-build` → `Java builds` → `DerivedData` (`189.8 → 210.3 GB` rolling summary). | Crisp static camera; checkboxes tick crimson on the beat. | Steady driving beat (`Bar 08.3–09.1`). | Live bar race finishing: **`bld` slams `24.27 s` (`132 MB`)** → **`3.3× faster`** badge pops while Keka bar keeps crawling toward `1:20.03` (`128 MB`)! |
| **S12** | `16.23–16.77 s` | `f487–f502` | `0.53 s` | Pull-Back to Review | Crisp zoom-out to full window showing **`Review cleanup` (`3 folders · 210.3 GB`)** + bright solid crimson **`Move 3 folders to Trash`** CTA button. | Fast `0.53 s` quartic ease-out (`1 - (1-t)^4`, matches Leech's `0.55 s` zoom!). | Crisp snare/kick lead (`16.50 s`). | Pull-back tilt reveal of **`w3_logs.png`** (`posix_spawn` zero-shell diagnostics + verified integrity) paired with binary size counters! |
| **S13** | `16.77–17.93 s` | `f503–f537` | `1.17 s` | Review Hold | Full-frame read of Review drawer (`go-build`, `Java builds`, `DerivedData`) + Trash CTA. | Calm reading hold (`avg MAD 0.11`). | Tension sustain into `Bar 10.1` climax! | Crisp **`317.4 KB` CLI · `493.6 KB` GUI · `0` Homebrew dylibs** kinetic spec lockup alongside `w3_logs.png`. |
| **S14** | `18.07–18.83 s` | `f542–f564` | `0.77 s` | **3D Isometric Cutaway Unfold** | Flat treemap splits & tilts into **3 stacked isometric floating planes** (`LEVEL 01 This Mac`, `LEVEL 02 Users`, `LEVEL 03 Home`), linked vertically by a **glowing sinuous blood tube** carrying pulsing bubbles through the folder drill-path! | **`0.77 s` cubic smoothstep `t²(3-2t)`** (matches Leech `0.82 s` 3D fold curve in `ui-research-leech.md`!). Peak `MAD 11.20` at `f548`. | **LOUDEST HIT (`Bar 10.1 / 18.00 s`, `pk 0.823`)!** | **3D Glass Card Stack Unfold!** Three `bld` UI layers (`Compress` + `Map` + `Celebrate`) separate into dramatic floating 3D isometric glass planes linked by a vertical pulsing crimson data/blood conduit! |
| **S15** | `18.83–22.33 s` | `f565–f669` | `3.50 s` | Hero 3D Hold | Long confident 3.5-second hold on the 3D stacked planes; blood bubbles rise continuously inside the translucent vertical conduit (`avg MAD 0.63`). | Ambient internal fluid motion only — iconic money shot! | **SIGNATURE POCKET DROP #2 (`19.50 s`, `-35.9 dB`)** → **`20.00 s` slam (`pk 0.803`)** → drive to `22.00 s`! | Hold on 3D floating `bld` glass stack with shimmering WebGL2 marbled blood veins & micro-aberration pulse on the `18.00 s` & `20.00 s` downbeats! |
| **S16** | `22.33–26.00 s` | `f670–f779` | `3.67 s` | Outro Bookend Title | **Hard cut** at `f670 (22.333 s, MAD 33.98)` straight back to crimson glowing **`LEECH`** wordmark + rule; **`BUILT WITH BLOOD`** fades in over `f671–f685 (~0.5 s)`, **`macOS`** fades in below, holding cleanly until `26.00 s`. | Bookend symmetry matching `S01`; subtitle stagger fade-in over subtle floating embers. | `Bar 12.1 (22.00 s)` hit → Pocket Drop #3 (`23.50 s`) → final decaying sub heartbeat (`24.00–25.55 s`). | Hard cut straight to **`bld.`** bone/crimson serif wordmark + **`brew install suwupnil/tap/bld`** terminal bar + **`bldzip.web.app`** + `github.com/suwupnil/bld` CTA fading tail at `24.00 s`! |

---

## 4. Exact Remake Blueprint for `bld` Launch Video

### 4.1 Production Target Specs (Upgraded Over Leech Reference)

| Parameter | Leech Reference | **`bld` Launch Film Target** | Why Better |
| :--- | :--- | :--- | :--- |
| Resolution | `1920 × 1080` | **`1920 × 1080`** (16:9) | Exact platform standard |
| Frame Rate | `30 fps` | **`60 fps`** (`1,440` frames) | Silky-smooth shader meniscus waves, 3D glides, cursor wake |
| Duration | `26.0 s` (13 bars) | **`24.0 s`** (`12` exact bars @ `120 BPM`) | Tighter zero-fat pacing for X/YouTube/landing-page autoplay |
| Color Depth / Look | Warm obsidian + crimson `#ff4e35` | `bld` obsidian **`#090708` / `#0b0809`**, marbled blood **`#330308 → #b81224 → #ee2b3c → #ff9b8e`**, warm bone **`#f4eae4`**, primary **`#d8152d`** | 100% cohesive with `native/bld_shaders.metal` & `bldzip.web.app` |
| Audio Mastering | `-17.2 LUFS`, corr `0.963` (near-mono) | **Procedural `48 kHz` stereo, `-14.0 LUFS ± 0.5`, true peak `<= -1.0 dBFS`, wider stereo pad/risers** | Web-standard loudness + cinematic headphone width |
| Encode | H.264 `4.73 Mbps` | `libx264 -pix_fmt yuv420p -movflags +faststart -crf 20` (`~10–15 MB` web MP4) + `launch-poster.jpg` + `demo-preview.gif` (`< 6 MB`) | Fast web streaming + crisp dark gradients with IGN dither |
| Rendering Engine | Native Blood Metal recording | **Pure-function-of-time `render(t)` WebGL2 + HTML5/CSS 3D Glass** (deterministic headless capture) | Frame-exact 60 fps perfection, zero dropped frames |

### 4.2 Verified Real `bld` Assets (Exact Paths & Pixel Dimensions)

| Asset Key | Source Path | Exact Dimensions | Role in Film |
| :--- | :--- | :--- | :--- |
| **Compress Empty** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w3_compress_empty.png` | `880 × 1292` (portrait) | Act I drop target intro (3D tilted glass card) |
| **Fluid Rising (R5)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w5_fluid_rising.png` | `880 × 1292` (portrait) | Act I live rising marbled blood compression (`58% · 6.7 KB / 11.6 KB`) |
| **Fluid Rising (R4 alt)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w4_fluid_rising.png` | `880 × 1292` (portrait) | Optional alternate frame reference (prefer R5 `w5_fluid_rising.png`) |
| **Fluid Celebrate (R5)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w5_fluid_celebrate.png` | `880 × 1292` (portrait) | Hero smash reveal: **`132 MB` / `24.3 s` / `390 MB → 132 MB · 66.2% saved`** |
| **Browse Map (Leech)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w5_browse_map_leech.png` | `1720 × 1160` (landscape) | Act II interactive blood-tank treemap + Detail Card (`mixed_browse.zip`, `48.6% saved`) |
| **Browse Map (Clean)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w5_browse_map_clean.png` | `1720 × 1160` (landscape) | Clean treemap transition frame before cursor stir / card pop |
| **Browse List (Zip Slip)** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w3_browse_list.png` | `1720 × 1160` (landscape) | Act II security & ratios (`../evil_escape.txt` + `/etc/passwd_fake` **`SLIP`** pills) |
| **Console Logs** | `/Users/swap/.gemini/antigravity-cli/brain/fab99569-50e3-477e-b8c9-0e6cc1b5c88e/w3_logs.png` | `1720 × 1584` (tall) | Act III zero-shell `posix_spawn` diagnostics drawer |
| **App Icon** | `/Users/swap/Developer/bld/macos/AppIcon.icns` (export via `sips -s format png`) | `1024 × 1024` | Closing lockup badge / favicon accent |

> **Framing Tip:** Never stretch portrait (`880×1292`) captures into landscape boxes. Float them inside beveled dark-glass macOS window frames (`border-radius: 16px`, `inset 0 1px rgba(244,234,228,0.12)` top specular edge, `0 32px 80px rgba(0,0,0,0.65)` drop shadow + `0 0 90px rgba(216,21,45,0.20)` crimson aura) positioned over the full-bleed `1920×1080` WebGL2 marbled blood-silk canvas!

### 4.3 WebGL2 Shader Spec (Ported Directly from `native/bld_shaders.metal`)

Implement one full-screen WebGL2 fragment shader driving background atmosphere, rising meniscus fills, and micro-hit impacts:

- **Clock:** `phase = time * (2π / 8.0)` — seamless 8-second harmonic loop (zero jump/wrap).
- **2-Pass Domain-Warped Marbled Blood (`bld_marbled_blood`):**
  - Rotation matrix `rot = mat2(0.8, -0.6, 0.6, 0.8)` to prevent axial banding.
  - Quintic C2 periodic gradient noise (exact port of `bld_grad_noise_periodic`).
  - Palette (linear → sRGB + `±0.5/255` IGN dither to eliminate H.264 banding on dark scenes!):
    - `kBgObsidian`: `#090708` `(0.00273, 0.00212, 0.00243)`
    - `kBloodClot`: `#330308` `(0.03310, 0.00091, 0.00243)`
    - `kBloodCurrent`: `#b81224` `(0.47930, 0.00605, 0.01764)`
    - `kBloodVein`: `#ee2b3c` `(0.85499, 0.02416, 0.04519)`
    - `kCrestScarlet`: `#ff5a52` `(1.00000, 0.10220, 0.08440)`
    - `kCrestHighlight`: `#ff9b8e` `(1.00000, 0.32780, 0.27050)`
    - `kBoneSpecular`: `#f4eae4` `(0.90470, 0.82280, 0.77580)`
- **Shallow-Water 3-Mode Meniscus Crest:**
  - `h = 0.52*sin(x*2π + 2*phase) + 0.30*cos(x*4π - 3*phase + 0.9) + 0.18*sin(x*6π + 5*phase + 1.8)`
  - Add pointer/cursor-reactive wake depression: `(1.0 - dx*dx) * exp(-0.5 * dx*dx)` with `dx = (uv.x - ptr.x) / 0.14`.
- **Film Polish Pass:** Subtle animated film grain (`±1.2%` luminance), radial vignette, and ultra-brief **chromatic aberration micro-hit** (`1.5–3.0 px` R/B horizontal split decaying over `0.14 s`) strictly on major bar downbeat impacts (`0.00 s`, `4.00 s`, `10.00 s`, `12.00 s`, `16.00 s`, `20.00 s`).

### 4.4 `bld` 24.0 s Shot-by-Shot Production Timeline (`60 fps`, `120 BPM`, `12 Bars`)

| Shot | Time (s) | Frames (`60 fps`) | Bar | Visual Choreography | Motion / Easing | Procedural Audio Cue (`-14 LUFS`) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **B01 — Hero Hook (Frame 0)** | `0.00 – 2.00` | `0–119` | Bar 1 | **Non-black Frame 0!** Monumental bone+crimson serif **`bld.`** (crimson period `#d8152d` pulsing), thin glowing rule, wide-tracked **`MACOS ARCHIVER · BUILT WITH BLOOD`**, faint **`317 KB CLI · 494 KB GUI`** floating over live swirling WebGL2 marbled blood silk + embers. | Instant full brightness Frame 0; slow `1.00 → 1.04` camera creep (`easeLinear`); micro chromatic pop at `0.00 s`. | `0.00 s`: Sub-bass drop (`55→36 Hz`) + muffled mechanical thud. `1.00 s`: Second heartbeat thump. Dark crimson stereo pad enters (`D1/A1`). |
| **B02 — Drop & Liquid Rise** | `2.00 – 4.00` | `120–239` | Bar 2 | Hard cut / iris burst into **`w3_compress_empty.png`** tilted gently in 3D (`rotateY: -12° → 0°`, `rotateX: 6° → 0°`), morphing cleanly into **`w5_fluid_rising.png`** while the **full-frame WebGL2 marbled blood meniscus rises behind & inside the frame (`0% → 72%`)** with fast rolling byte counter (`0 → 248 MB`). | Spring settle (`cubic-bezier(0.16, 1, 0.3, 1)` over `0.65 s`) + rising viscous liquid wave (`k=46, c=8`). | `2.00 s`: Crisp snap whoosh + UI tick. `2.50–3.90 s`: Rising filtered liquid sweep + accelerating sub-riser. |
| **B03 — Celebration Smash** | `4.00 – 6.00` | `240–359` | Bar 3 | **Beat Drop!** Meniscus hits `100%` and cross-blooms straight into **`w5_fluid_celebrate.png`** — massive bone serif **`132 MB`** / **`24.3 s`** / **`390 MB → 132 MB · 66.2% saved`** flanked by kinetic callout chips (`Native Metal · 60fps` / `AE-2 AES-256`). Hold `1.4 s` for clean read! | Quick `0.28 s` overshoot scale pop (`0.94 → 1.02 → 1.00`) + subtle blood-silk swirl hold (`4.30–6.00 s`). | **`4.00 s` FULL DROP:** Deep kick + stereo clap + driving 8th-note hi-hat groove launches! Subtle glass chime overtone on checkmark. |
| **B04 — Benchmark Smash Race** | `6.00 – 9.50` | `360–569` | Bars 4–5.75 | Whip-pan left onto pure obsidian stage: **Real 390 MB Folder Race!** Top bar **`Keka`** (`#523e42` muted bar crawling slowly with live timer `0:00 → 1:20.03 · 128 MB`), bottom bar **`bld`** (blazing marbled crimson liquid rocket hitting **`24.27 s · 132 MB`** at `t=7.70 s`!). At finish, **`3.3× FASTER`** bone/crimson stamp slams down with micro-shake + ember burst! Honest caption below: `390 MB folder · max compression · Apple Silicon`. | Exponential race sprint (`bld` hits `100%` in `1.5 s`, Keka hits ~`30%` proportional mark before fast-forwarding to `1:20.03` ghost finish). Hold `1.3 s` to read! | Steady 4/4 kick + tight ticks counting every `0.2 s`; **`7.70 s`** metallic slam + bass punch on `3.3× FASTER` stamp! |
| **B05 — Blood-Tank Treemap & Cursor Wake** | `9.50 – 12.00` | `570–719` | Bars 5.75–6 | **Leech signature moment!** Slide smoothly into full-width **`w5_browse_map_clean.png`** (`1720×1160` glass bezel), **animated sleek minimal bone-ring cursor** arcs across the `data.bin` → `main.blood` tiles **generating live WebGL2 crimson meniscus wakes**, then clicks to snap open **`w5_browse_map_leech.png`** Selection Detail Card (`4.1 KB · -0.1% · Extract Selected`). | `0.55 s` quartic ease-out (`1 - (1-t)^4`) glide in; smooth Catmull-Rom cursor curve; `11.50–12.00 s` dramatic visual tension dip before Act III. | **`10.00 s`** beat hit + fluid swish foley tracking cursor velocity; mechanical click at `10.90 s`; **Pocket Drop #1 (`11.50–12.00 s`, `-38 dB` silence)**! |
| **B06 — Security List & Zip Slip Block** | `12.00 – 14.50` | `720–869` | Bars 7–8.25 | **Post-drop slam!** Crisp flip transition (`List` pill lights up) into **`w3_browse_list.png`** with animated camera zoom (`1.00 → 1.38×`) focusing straight on **`../evil_escape.txt`** & **`/etc/passwd_fake`** red **`SLIP`** badges + **`97.8%`** saved underline, with crisp editorial badge **`ZIP SLIP BLOCKED · ZERO-SHELL posix_spawn`**. Hold `1.35 s`. | Snappy `0.40 s` spring reflow + smooth eased push-in zoom (`cubic-bezier(0.16, 1, 0.3, 1)`). | **`12.00 s` SLAM** (big kick + wide stereo stab); subtle warning double-tick on `SLIP` highlight (`12.80 s`). |
| **B07 — Console Logs & Tiny Footprint** | `14.50 – 16.50` | `870–989` | Bars 8.25–9.25 | Smooth vertical reveal gliding across **`w3_logs.png`** (dimmed gracefully on left) paired with crisp stacked **kinetic monospace/serif counters** on right: **`317.4 KB`** `CLI` · **`493.6 KB`** `macOS GUI` · **`0`** `Homebrew dylibs` · **`50/50`** `tests passing`. | Staggered `80 ms` spring slide-ups (`translateY 24px → 0`, `opacity 0 → 1`), rolling tabular counters. | Taut synth snare/tom build + rapid crisp typewriter/counter ticks (`14.6–15.6 s`). |
| **B08 — 3D Isometric Glass Stack (Signature Money Shot)** | `16.50 – 20.00` | `990–1199` | Bars 9.25–10 | **Leech `S14/S15` Homage!** Three floating **3D isometric glass planes** unfold smoothly (`0.78 s`, cubic smoothstep `t²(3-2t)`) stacked vertically over deep obsidian: Bottom = **`w3_logs.png`**, Middle = **`w5_browse_map_leech.png`**, Top = **`w5_fluid_celebrate.png`** — pierced by a **glowing vertical pulsing crimson blood conduit** carrying rising glowing particles from engine → treemap → result! Hold `2.7 s` with slow subtle `±3°` orbital camera drift. | **`0.78 s` cubic smoothstep unfold**, then slow continuous `±3°` orbit + particle flow inside conduit. | **`16.50 s` climax rise** → **Pocket Drop #2 (`19.50–20.00 s`, `-38 dB` silence)** right before outro smash! |
| **B09 — Closing CTA Bookend** | `20.00 – 24.00` | `1200–1439` | Bars 11–12 | **Hard cut on `20.00 s` downbeat** straight back to monumental **`bld.`** serif + exported `AppIcon` subtle mark above **`brew install suwupnil/tap/bld`** frosted obsidian terminal command bar (with subtle blinking crimson caret + one-click copy icon flash), crisp **`bldzip.web.app`** + **`github.com/suwupnil/bld`** footer, and faint **`Built with Blood 0.0.22 · MIT`**. Holds crisp & readable for `4.0 s`! | Hard cut on `bld.`, staggered `0.45 s` fade-up on terminal bar & URLs, subtle blood-silk background breathing, clean `0.6 s` audio/visual tail settle. | **`20.00 s` FINAL SLAM** (deepest sub + shimmering reverb chord tail); `22.00 s` warm sub resolve pulse; smooth fade to `-∞` at `23.85 s`. |

### 4.5 Procedural Audio Synthesis Spec (`48 kHz` Stereo, `-14.0 LUFS`)

For `@launch-video`'s Python/JS procedural synth:
1. **Kick / Sub-Drop:** Sine sweep `110 Hz → 42 Hz` (exponential `tau = 45 ms`) layered with low-pass `240 Hz` punch click; longer `85→34 Hz` drops on `0.00, 4.00, 12.00, 16.50, 20.00 s`.
2. **Dark Crimson Drone Pad (Stereo):** Detuned saw/triangle pair (`D1 = 36.7 Hz` + `A1 = 55 Hz` + fifth shimmer `±7 cents` panned L/R for wide stereo correlation `~0.45–0.65`, much richer than Leech's `0.963`!). Low-pass swept dynamically from `180 Hz` (intro/pockets) → `900 Hz` (climax).
3. **8th-Note Hi-Hats & Texture:** Band-passed (`6–11 kHz`) short metallic noise bursts (`22 ms` decay) on every `0.25 s` starting Bar 3 (`4.00 s`), ducked completely during Pocket Drops (`11.50–12.00 s`, `19.50–20.00 s`).
4. **Liquid Riser & Wake Whoosh:** Dual resonant band-pass noise sweeping `250 Hz → 2.4 kHz` timed to the rising fluid (`2.50–4.00 s`) and subtle velocity-mapped pink noise wash tracking cursor wake (`9.80–11.10 s`).
5. **Mechanical UI Clicks & Stamps:** Ultra-short (`6–12 ms`) high-Q resonant pops (`1.8 kHz`, `3.2 kHz`) synced frame-accurately to `Map` toggle, `SLIP` highlight, benchmark `3.3×` slam (layered with `220 Hz` metallic ring), and terminal bar appearance.
6. **Mastering Chain:** Soft-clip saturation → `sidechain`-style gentle duck (`-3.5 dB` on pad during kicks) → `ffmpeg loudnorm=I=-14.0:TP=-1.0:LRA=7.0` two-pass normalize → confirm exact integrated LUFS **`-14.0 ± 0.5`** and true peak **`<= -1.0 dBFS`** via `ffmpeg -af ebur128`.

### 4.6 Quality Gates for `@launch-video`

- [ ] **Frame 0 check:** Striking full-brightness `bld.` hero frame (zero black fade-in).
- [ ] **Reading holds:** Every data state (`132 MB`, `3.3× FASTER`, `SLIP`, `317.4 KB / 493.6 KB`, `brew install suwupnil/tap/bld`) holds cleanly readable for **`>= 1.0 s`**.
- [ ] **Aspect ratios:** Zero distortion of `880×1292` portrait vs `1720×1160` landscape screenshots.
- [ ] **No H.264 dark banding:** Apply `±0.5/255` IGN dither in WebGL2 fragment shader + light film grain before `-crf 20` encode.
- [ ] **Audio sync:** Both Pocket Drops (`11.50–12.00 s`, `19.50–20.00 s`) align dead-center with their transitions, and final master measures **`-14.0 ± 0.5 LUFS`**, **`TP <= -1.0 dBFS`**.
- [ ] **Deliverables:**
  - `/Users/swap/Developer/bld/public/assets/bld-launch.mp4` (`1920×1080`, `60 fps`, `24.0 s`, `< 15 MB`, `+faststart`)
  - `/Users/swap/Developer/bld/public/assets/launch-poster.jpg` (crisp frame from `S08` / `B08` 3D stack or `B03` celebration)
  - `/Users/swap/Developer/bld/docs/images/demo-preview.gif` (`< 6 MB` optimized loop)

---

## 5. Reference Contact Sheets (Scratch Artifacts)

All extracted reference sheets and keyframes are stored outside the git repo in:
`/Users/swap/.gemini/antigravity-cli/brain/5a3364f8-7742-4356-87c2-c472c717669e/scratch/`

- `sheets/overview_1fps_5x6.jpg` — Full 26 s timeline at 1 fps
- `sheets/dense_00_13_2fps.jpg` & `sheets/dense_13_26_2fps.jpg` — Full video at 2 fps
- `sheets/cut_01_67.jpg`, `sheets/cut_09_83.jpg`, `sheets/cut_22_33.jpg` — 15 fps forensic cut sheets
- `sheets/move_07_3_zoom_in.jpg`, `sheets/move_11_2_fluid_rise.jpg`, `sheets/move_14_0_scroll_out.jpg`, `sheets/move_18_0_3d_stack.jpg` — 10 fps camera/shader/3D motion sheets
- `keyframes/kf_*.png` — Full-resolution `1920×1080` probe frames
