# Leech Craft & Motion Study for the `bld` UI Redesign

**Reference Repository:** `cyriltovena/leech` (MIT, shallow-cloned to `/tmp/leech-ref`)  
**Inspected Sources:** `look.blood`, `liquid.blood`, `map.blood`, `flow.blood`, `app.blood`, `main.blood`, `shots.blood`, `docs/leech.png`, `site/trace.png`, `site/style.css`, `site/map.js`, `README.md`  
**Current `bld` Baseline:** `gui_compress_r2.png`, `gui_browse.png`, `gui_logs_r2.png`, plus read-only checks of `native/shim_gui.m` and `native/bld_shaders.metal`  
**Note:** Design patterns, color ratios, typography rules, and mathematical constants are extracted and adapted for `bld`'s AppKit + Metal architecture — no Leech source code is copied verbatim.

---

## Executive Summary: Why Leech Looks Designed (Not "Vibe Coded")

Leech feels expensive and deliberate because of **five disciplined constraints**:

1. **Color ratio restraint (~82 / 15 / 3):** Warm rose-tinted obsidian neutrals (`#0b0809`, `#1a1416`, `#2a2123`) carry ~82% of pixels, crimson liquid/bars carry ~15%, and bone ink (`#f4eae4`) carries ~3%. Zero traffic-light neon greens or competing accent slabs.
2. **Surface elevation over wireframe boxes:** Leech places controls directly on the `#0b0809` canvas using tonal shifts and `3 pt`-padded segmented tracks instead of wrapping every section, field, button, and badge in a `1 px` rounded border.
3. **Real typography hierarchy & hard legibility floor:** Display Serif (`New York`, `24–41 pt`) is reserved strictly for hero numbers and wordmark; UI Sans stays at **`11.0–15.0 pt`** (no `9.0 pt` or `9.5 pt` captions anywhere in standard UI chrome); one ink color (`#f4eae4`) runs through calibrated alpha tiers.
4. **Physical motion driven by real equations, zero idle noise:** An underdamped spring drives fill levels, a 3-mode shallow-water dispersion equation drives surface ripples, exponential smoothing glides layouts and counters, and settled tiles **stop animating completely** so the CPU sleeps.
5. **Data is the primary visual texture:** Instead of hollow boxes and empty table columns, every view communicates quantity visually — squarified treemaps, liquid-filled category bars, `2 pt` proportional file underlines, and a live capacity tube.

---

## 1. Color Palette, Surface Hierarchy & Depth Without Boxy Borders

### 1.1 Exact Leech Surface & Accent Tokens

| Role | Hex / Linear RGB | Where Leech Uses It | Ratio Target |
|---|---|---|---|
| Canvas background | `#0b0809` (lin `0.0033, 0.0024, 0.0027`) | Window root, right panel background, label scrims | Dominant (~55–65%) |
| Recessed / control base | `#1a1416` (`SOLID`) | Segmented tracks, idle buttons, search input, tube track, single inspector card | ~15–20% |
| Hover lift | `#2a2123` (`LIFTED`) | Button hover, row hover, breadcrumb hover | Interactive only |
| Active / selected pill | `#513339` (hover `#624046`) | Selected tab, active mode toggle, active size/age segment | Sparingly |
| Subtle hairline | `#382c2e` / `#392c2e` | ONLY on tube track, search input (active `#98515a`), inspector card, checkbox (`#726065` idle) | Minimal |
| Primary bone ink | `#f4eae4` (`BONE`) | All text and active selection rings (never stark `#ffffff` except armed confirmation flip) | ~3% |
| Primary crimson | `#d8152d` (`FRESH`, hover `#ec2a40`) | Primary destructive/action CTA, checked checkbox fill | Action focus |
| Deep crimson | `#4a0410` (`DEEP`) | Active file-trace row tint, armed CTA inverted ink | Sub-surface |
| Liquid body (linear) | fresh `(0.86, 0.018, 0.030)` → rich `(0.42, 0.0040, 0.014)` → deep `(0.050, 0.0009, 0.0042)` | Glass vessel fill, category bar fill | Hero data viz (~10–15%) |
| Meniscus / light edge | linear `(1.0, 0.215, 0.150)` / web `#ff7579`–`#ff988a` | Wave crest, bar right lip, caret ink, uppercase eyebrow accent | Pinpoint (<1%) |
| Ambient additive halo | linear `(0.40, 0.010, 0.018)` (picked bone `(0.30, 0.26, 0.24)`) | Soft bloom radiating `34 pt` outside filled vessels (additive, `alpha = 0`) | Atmospheric |

### 1.2 How Leech Builds Depth Without Stacked Borders

Compare what Leech *does not* do: in `docs/leech.png` and `site/trace.png`, the entire 340 pt right sidebar sits **directly on `#0b0809`** with **zero enclosing card border**. Controls stack via rhythm and surface contrast alone.

| Component | Leech Recipe | Why It Beats `1 px` Wireframes |
|---|---|---|
| Secondary buttons (`Flat`, `3D`, `Rescan`, `Open`, `Copy Path`) | **Zero border**, `#1a1416` fill → `#2a2123` hover, `radius: 6–8 pt` | Eliminates double-line visual clutter next to adjacent controls |
| Segmented controls (`All files / Matches only`, range filters) | **Zero border**, `#1a1416` container (`radius: 8–9 pt`, `pad: 3 pt`) + `#513339` active pill (`radius: 6 pt`) | Crisp figure-ground separation via hue/luminance shift alone |
| Sidebar bar rows (`Categories`) | `border_w: 1.0`, **alpha `0.0`** when inactive → bone `0.8` only when selected | Interactive state lights up; resting rows dissolve cleanly into the canvas |
| List rows (`Largest files`, `file_list`) | **Zero borders, zero zebra striping, zero horizontal gridlines**; transparent → `#2a2123` hover; `2 pt` bottom proportional bar (`#915b62` idle, `#ff4654` active) | Whitespace + alignment + data underline replace table cage lines |
| Inspector Card | **At most 1** bordered card (`#1a1416`, `radius: 12 pt`, `1 px #382c2e`) | A border means "elevated modal focus", not "generic container" |
| Glass container framing (`site/style.css` demo frame) | Subtle diagonal gradient (`#2c2526 → #141012 → #0d0a0c`) + `inset 0 1px rgba(255,255,255,0.09)` top specular hairline + `inset 0 -5px 14px rgba(0,0,0,0.25)` bottom shade + soft drop shadow (`0 32px 60px rgba(0,0,0,0.6)`) + ultra-faint crimson ambient aura (`0 0 105px #e00c2214`) | Specular top edge + bottom inner darkening tricks the eye into seeing physical thickness without heavy outlines |
| Dark glass vessels (treemap tiles) | Top-to-bottom tint `(0.0205, 0.0150, 0.0160) → (0.0085, 0.0060, 0.0066)`, per-tile hash jitter (`0.80–1.20×`), inward wall AO (`0.62 + 0.38 * smoothstep`), top-left directional bounce `+0.0065 * exp(...)`, warm-rose glass rim streaks | Each cell catches light differently — organic material depth instead of flat CSS rectangles |
| Anti-banding dither | Interleaved gradient noise (`ign_dither_srgb`) on every filled surface and `ign_dither * 0.077` on additive halos | Eliminates ugly 8-bit contour steps across dark obsidian/crimson gradients |

**Actionable `bld` Rule:** Cap visible `1 px` bordered containers per screen at **2 maximum** (e.g., primary drop/preview stage + single active inspector/search control, or `0` on toolbars/segmented pills/log drawer frame). Replace inner borders with `#141011` / `#1a1416` / `#241c1e` tonal wells plus a `0.5–1 px` top specular inner hairline (`rgba(244, 234, 228, 0.06–0.09)`).

---

## 2. Typography Hierarchy, Pairing & Minimum Sizes

### 2.1 Three-Voice Font Pairing

| Voice | Leech Font | `bld` AppKit Equivalent | Strict Role |
|---|---|---|---|
| **Display Serif** | `NewYork.ttf` (`ui.FACE_USER`, face index `2`) | `NewYork-Regular/Semibold/Bold` → `NSFontDescriptorSystemDesignSerif` fallback | **Only** wordmark and hero byte totals / big savings metrics. Never buttons, hints, or dense lists. |
| **UI Sans** | System sans (`Regular`, `Medium`, `Semibold`) | `SF Pro` (`systemFontOfSize:weight:`) + **`monospacedDigitSystemFontOfSize:weight:`** for aligned numeric counters/badges | All labels, buttons, tabs, segmented pills, metadata, notices, card copy |
| **Technical Mono** | `SFMono-Regular, Menlo, Consolas` (`site/style.css`) | `monospacedSystemFontOfSize:weight:` | Paths, format codes/extensions (`.zip`, `deflate -6`), CLI flags, log stream entries, uppercase micro-eyebrows (tracked `+0.08–0.10 em`) |

> **Why tabular sans beats mono for table numbers:** Using `monospacedDigitSystemFontOfSize:` on `SIZE`, `PACKED`, `RATIO`, and summary counts gives razor-straight vertical column alignment **without** the wide, robotic spacing of full monospace on every character (keep full monospace for `PATH`, format backend tags, and logs).

### 2.2 Exact Leech Scale vs. Current `bld` Floor

| Element | Leech Size & Weight | Current `bld` (`shim_gui.m`) | Status / Target for `bld` |
|---|---|---|---|
| Hero wordmark | `32 pt` wide / `23 pt` compact (New York) | `17.5 pt` (`bld.`) | **Too timid** → `22–26 pt` New York Bold |
| Hero byte total | `41 pt` (`36 pt` at `≥100 GB`) (New York) | `22 pt` (only shown after drop) | Target `28–34 pt` New York for staged total & before→after savings |
| Card byte total | `32 pt` (`22 pt` narrow) (New York) | *(none)* | Target `24–28 pt` New York in Browse summary hero |
| Panel / modal title | `21 pt` Semibold | *(none)* | Target `16–18 pt` Semibold |
| Breadcrumbs / card heading | `15 pt` Medium/Semibold (`12 pt` narrow) | `12 pt` mono filename | Target `13.5–15 pt` Semibold |
| Standard rows, search, buttons, category labels | **`12.0–13.0 pt`** Medium/Semibold | `11.0–12.5 pt` | Standardize body/controls to **`12.5–13.0 pt`**, secondary buttons **`12.0 pt`** |
| Metadata, hints, subtitles, pager, notices | **`11.0–11.5 pt`** Regular/Medium | **`9.0–10.5 pt`** | **Critical fix** — raise hard floor to **`11.0 pt`**! |
| Eyebrow micro-label (`LEVEL 01`, tracked caps) | `10.5 pt` (`site`: `12 px` mono) | `10.0 pt` table headers/pills | Target **`11.0 pt`** Semibold tracked `+0.06 em` |
| Slider stop labels | *(N/A — uses `12 pt` segment labels)* | **`9.0 pt`** | **Critical fix** → **`11.0 pt`** (active `Semibold` bone `1.0`, inactive `0.62`) |
| Small caption / AES warning / split hint | *(never below `11.0 pt`)* | **`9.5 pt`** | **Critical fix** → **`11.0 pt`** |
| Log drawer text | *(N/A)* | **`10.8 pt`** | Target **`11.5–12.0 pt`** mono with `1.45×` line height (`~17 pt`) |

### 2.3 Single-Ink Alpha Hierarchy & Optical Details

Instead of mixing unrelated grays (`#99888b`, `#b8a8a3`, `#a89698`), Leech drives hierarchy from **one bone ink (`#f4eae4`) at calibrated alpha steps**:
- `1.00`: Hero figures, active titles, primary CTA text, selected segment text
- `0.94–0.96`: Primary row names, category names, active values
- `0.82–0.86`: Section headings, filter titles, footer readouts
- `0.72–0.78`: Inactive buttons, secondary metadata, breadcrumbs
- `0.60–0.68`: Hints, placeholders, item counts, unselected secondary captions
- `0.38`: De-emphasized filler ("small files" rest bucket)
- `0.30`: Structural separators (`›`)
- **Disabled controls:** Never make a disabled control's *explanation subtitle* brighter than its own label (current `bld` bug on AES-256!). Keep disabled label at `0.48` and helper caption at `0.40–0.44` or shift warning into an explicit contextual accent chip when relevant.
- **Cap-height vertical centering (`text_trim: .Cap`):** Align button text by cap height, not font ascender+descender box. In AppKit, audit `baselineOffset` or center a label subview on optical cap center so `Browse ↗`, `Logs`, `Extract All`, and `⌘L` sit dead-center vertically.
- **Directional truncation:** Use **front truncation** (`…/parent/file.zip`) for full filesystem paths (the tail identifies the target) and **middle truncation** (`arch…v2.zip`) for filenames/archive entries (preserving both prefix and extension).

---

## 3. Motion, Spring Physics & Interaction Feel

Leech feels physically alive without ever feeling busy or laggy. Extract these exact equations and constants for `bld`:

### 3.1 Physical Constants & Easing Curves

| Mechanism | Formula / Constants | Feel & Purpose in `bld` |
|---|---|---|
| **Liquid fill spring** (viscous overshoot) | `a = 46.0 * (goal - level) - 8.0 * speed` ($\omega_0 \approx 6.78\text{ rad/s}$, $\zeta \approx 0.59$, ~10% overshoot; sleep when `|Δ| < 0.0008` and `|v| < 0.003`) | Drives progress liquid level, staged-fill gauge, and before→after savings drain bar so changes settle like thick fluid |
| **Shallow-water wave modes** (`n = 0, 1, 2`) | $k_n = (n+1)\pi / w$, $\omega_n^2 = g \cdot k_n \tanh(k_n d)$ with $g = 700\text{ pt/s}^2$, modal damping $\gamma_n = 0.7 + 0.5n$; integrate in **two `0.5 * dt` substeps** per frame; soft-limit excursion via `most * tanh(s / most)` | Narrow bars ripple quickly; wide treemap tiles heave slowly — **zero per-size tuning**. Soft `tanh` prevents liquid from clipping lids/floors |
| **Pointer stir / wake** | Hover force = `min(62.0, pointerSpeedPx * 3.2)`; click impulse = `150.0`; nav impulse = `±46.0`; stir decays via `exp(-dt * 1.45)` (category bar stir: `exp(-dt * 2.8)`) | Hovering across staged treemap tiles or progress/composition bars subtly depresses the meniscus with a displaced side wake: `(1 - dx²) * exp(-0.5 * dx²)` |
| **Bar / share smoothing** | Exponential approach `1 - exp(-dt * 10.0)` | Smoothly re-proportions stacked bars and category rows when files are added/removed/filtered |
| **Hero numeric counter roll** | `shown += (goal - shown) * (1 - exp(-dt * 6.0))` | Displayed byte total and saved-bytes counter visibly glide to their final value instead of snapping abruptly |
| **Treemap tile glide** | `1 - exp(-dt * 11.0)` (settled) / `1 - exp(-dt * 7.0)` (streaming updates); fade-in linear `+dt * 3.0` (`~0.33 s`) | When files change or window resizes, existing tiles retain their liquid state and glide smoothly to new rectangles |
| **Moving-label suppression** | Label opacity = `clamp(1.3 - maxDeltaFrac * 14.0, 0.0, 1.0)` | Hides tile text while tiles move quickly — eliminates unreadable smeared text mid-transition |
| **Drill-in / zoom transition** | `0.55 s` linear clock, **quartic ease-out** `e = 1 - (1 - t)^4`; outer fades `(1 - d)^2`, inner fades `min(1, d * 1.6)` | Fast initial launch, long velvety landing when switching `List ↔ Map` or drilling into an archive subfolder |
| **3D / drawer fold curve** | `0.82 s` (use `0.22–0.28 s` for AppKit drawer resize!), **cubic smoothstep** `t² * (3 - 2t)`; interpolate projected bounds directly rather than raw angles | Prevents overshoot past window edges during mode transitions (`Compress ↔ Browse`, `Logs` drawer) |
| **Seamless 8.0 s clock** | `time = fmod(time + dt, 8.0)`; every wave uses integer multiples of `2π * (time / 8.0)` | Infinite ambient smoothness with zero wrap seam or float precision loss |
| **Drop / drag-over glow** | Target `drag_amount` approaches `1.0` smoothly on enter; cursor radial bloom `exp(-dist / 0.18)` + `2–4 pt` core rim | Magnetic pointer feedback that confirms drop targeting before mouse release |

### 3.2 Hover, Active & Zero-Idle-CPU Discipline

- **Hover states:** Dark glass multiplies brightness by `1.6–1.7×` (subtle, warm!); blood fill brightens `1.22×`; buttons lift one surface stop (`#1a1416 → #2a2123`, `#513339 → #624046`); edges shift subtly toward warm bone `(0.62, 0.50, 0.47)`. **No jumpy scale bounces on standard buttons.**
- **Selection states:** `picked` tile receives a `2.25 pt` inset warm-bone ring `(0.93, 0.85, 0.80)` + soft bone outer halo (instead of aggressive pulsing crimson).
- **Armed confirmation (destructive actions like Trash):** Button cleanly inverts (`#d8152d` bone-text → `#f4eae4` deep-crimson-text) — unmistakable without spawning an alert dialog.
- **Zero-timer rule on settled UI:** Mirror `liquid.blood`'s rule: *"Never light settled tiles on a timer."* Stop high-frequency rendering (`60 fps` → idle) once springs, waves, pulses, drag glow, and active I/O settle. Respect `accessibilityDisplayShouldReduceMotion` by freezing waves/caustics/drifts to crisp static frames.
- **Note on `bld`'s current `NSTimer`:** `shim_gui.m:2555` currently runs a `1/60 s` `NSTimer` continuously even when idle unless Reduce Motion is enabled. Gate redraws behind an explicit `needsAnimation` / `moving` flag (matching `App.advance() -> bool` in Leech!) so idle `bld` uses **~0% CPU/GPU**.

---

## 4. Exact Critique of Current `bld` Screenshots

### 4.1 `gui_compress_r2.png` (Compact Compress Window)

| # | Flaw Seen in Screenshot | Root Cause in `shim_gui.m` | Craft Impact |
|---|---|---|---|
| 1 | **Painfully tiny micro-text** on slider stops (`Store` … `Ultra`), `AE-2 AES-256 · stock unzip cannot decrypt`, `deflate · -6`, `.zip`, `Ready` | `9.0 pt` tick labels (`:1526`), `9.5 pt` hints (`:1543, :1575`), `10.0 pt` pills & footer (`:1508, :1633, :1793`), `10.5 pt` drop sub-label (`:1625`) | Fails quick-glance legibility; screams cramped prototype |
| 2 | **Wireframe box soup (9+ stacked borders)** | `1 px` borders on `Format` popup, `optionsCard`, `Split`, `Password`, `Repeat`, `Browse`, `Logs`, dashed drop box, `.zip` badge (`0.75 px`), progress pill, `⌘L` button | Every element shouts equally; destroys depth and calm |
| 3 | **Awkward default `NSSlider` & uneven stop ticks** | Native `NSSlider` renders a blinding white thumb (`#ffffff`), flat gray track (`trackFillColor` barely visible on dark appearance), tiny misaligned tick dots above `9 pt` text sitting too close to `Split:` | Looks dropped in from stock AppKit without visual integration |
| 4 | **Competing horizontal alignment axes** | `Format:` left-aligned, `Split:/Password:/Repeat:` right-aligned inside card, checkboxes left-aligned, drop zone centered | Eye zigzags down a narrow `360 pt` column |
| 5 | **Redundant `"Ready"` double stack** | Full-width `Compress` CTA jammed against an empty dark `Ready` pill, immediately above a footer *also* displaying `Ready` | Wastes ~40 pt vertically and looks like unedited template wiring |
| 6 | **Inverted disabled hierarchy on AES-256** | Disabled label `Use AES-256 encryption` is very dark right above a *brighter* `9.5 pt` subtitle (`AE-2 AES-256…`) | Draws attention to the explanation of a control you can barely read |
| 7 | **Timid wordmark & raw shortcut formatting** | `bld.` is only `17.5 pt` centered next to cramped top-right pills; `ZIP ⌃⇧Z` runs raw symbols inline with the label | Lacks macOS app identity and typographic poise |
| 8 | **Dead hollow drop zone / zero alive data viz** | Dashed rectangle with static text; no proportional breakdown, hero byte figure, or format visual until after action | Feels static compared to Leech's living glass-and-crimson vessels |

### 4.2 `gui_browse.png` (WinRAR-Style Archive Browser)

| # | Flaw Seen in Screenshot | Root Cause in `shim_gui.m` | Craft Impact |
|---|---|---|---|
| 1 | **Blinding full-width neon-green progress bar (`"5 entries loaded"`)** | `u.mode == 2` fills 100% of `_progressView` with saturated `#34c77b` (`bld_shaders.metal:326`) | Completely shatters the obsidian + crimson brand identity; looks like a Bootstrap/Tailwind success alert |
| 2 | **Empty wasted columns (`PACKED`, `RATIO`)** | Zip list metadata omitted packed sizes, leaving ~40% of the table width as lone `—` dashes with rigid vertical header dividers | Dead real estate; draws attention to missing data instead of showing file dominance |
| 3 | **6 stacked horizontal chrome bands / 5 boxed layers** | Titlebar → 4 bordered toolbar buttons → bordered `mixed_browse.zip` card → bordered Zip Slip red banner → bordered table container → green bar → footer | Heavy stacked layout; wastes vertical height before showing row 1 |
| 4 | **No visual size proportion / zero Leech-style data viz** | `1.4 KB` `src/main.blood` looks visually identical to `16 B` `../evil_escape.txt` | User cannot instantly see what dominates the archive |
| 5 | **Cramped CJK + mono row rhythm** | `11.0 pt` mono inside `24 pt` row height with harsh horizontal gridlines (`:1762`); `assets/日本語ファイル.txt` sits tight against top/bottom lines | Feels like a raw debug table, not a polished macOS browser |
| 6 | **Redundant status copy & small stats** | Green bar says `"5 entries loaded"` while footer right below says `"Opened mixed_browse.zip (0ms)"`; stats line `5 items · 2.1 KB → 359 B (82.9% saved)` is `10.5 pt` mono | Hides the most impressive metric (`82.9% saved`!) inside tiny micro-text |
| 7 | **Toolbar buttons read like generic web pills** | `Extract All` flat red slab + 3 floating bordered pills (`Extract Selected`, `Test Integrity`, `Add Files...`) | Needs unified tonal control strip (Leech style) with clear primary vs secondary hierarchy |

### 4.3 `gui_logs_r2.png` (Expanded Diagnostics Drawer)

| # | Flaw Seen in Screenshot | Root Cause in `shim_gui.m` | Craft Impact |
|---|---|---|---|
| 1 | **7th bolted-on bordered box + stacked neon-green bar** | `_logDrawer` adds another `1 px` rounded box beneath the already busy Browse view + green slab | Window balloons to `760 × 710` feeling cluttered and boxed-in |
| 2 | **Tiny cramped log text & jagged continuation alignment** | `10.8 pt` mono (`:1185`), minimal inner margins, un-timestamped `exec:` lines align flush-left with `02:56:53` timestamps | Eye struggles to scan entries vs spawned subprocess args |
| 3 | **Ambiguous `⌘L` button placement** | Footer `⌘L` toggle sits between the green bar and the drawer it controls | Unclear which panel `⌘L` belongs to |
| 4 | **Flat, low-contrast filter pill (`All | Warn | Err`)** | Muddy gray active state + 3 separate bordered action buttons (`Copy Log`, `Save...`, `Clear`) on the right | Inconsistent with obsidian/plum active pill language (`#513339`) |
| 5 | **No typographic hierarchy inside log entries** | Timestamp, level tag, command verb, flags, and file paths all carry nearly identical visual weight | Hard to spot `[ERR]` / `[WARN]` / `[CMD]` in a real multi-hundred-line job |

---

## 5. Bringing Leech's Alive Data Visualization into `bld`

`bld` can keep its **sub-400 KB native AppKit + Metal binary** and gain Leech's signature "living obsidian instrument" craft with **five focused upgrades**:

### 5.1 Compress View — Live Staged-Input Treemap / Proportional Crimson Bar

When files/folders are staged (replacing the hollow dashed box):
- **Compact mode (`> 24` items or tight height):** A single borderless **stacked horizontal proportional bar** (`14–18 pt` tall, `radius: 7 pt`, `2 pt` obsidian gaps) representing each top input file/folder by byte share, plus a crisp **New York serif total** (`28–32 pt`, exponentially rolled via `1 - exp(-dt * 6.0)`).
- **Rich mode (`≤ 24` items, staged canvas):** A **squarified mini-treemap** using Bruls–Huizing–van Wijk bisection (`squarify`: track worst aspect ratio `max(side²·big/next², next²/(side²·small))`, `gap = 2.5 pt`, `MIN_AREA = 70 pt²`, snap coordinates to `0.5 pt` for Retina sharpness, overflow into subtle `"other files"` bucket).
- **Semantic fill encoding (adapted from Leech's "bloat level" → `bld`'s "compressibility"):**
  - High-compressibility files (text, source, logs, uncompressed assets, folders): **rich liquid crimson glass** (`#ad0d1f → #ef2430`) with slow surface meniscus & caustic sheen when hovered.
  - Already-compressed media/archives (`.zip`, `.jpg`, `.png`, `.mp4`, `.dmg`, `.zst`, `.7z`, `.pdf`): **muted dark obsidian glass** (`#1f181a → #130e10`), visually teaching the user *why* a level slider will or won't shrink their archive!
- **Pointer hover:** Gently stirs the hovered tile (`stir` + `contact`), illuminates a subtle warm rim, and updates a clean single-line `11.5 pt` caption directly beneath (`filename · 420 MB · 61% of total · compressible`).
- **Empty state:** Instead of a heavy dashed wireframe cage, draw a recessed soft tonal well (`#120d0f`) with faint specular top hairline, subtle animated drag-over magnetic rim in Metal, and crisp centered `13 pt` call-to-action + subtle blood-drop/compress glyph.

### 5.2 Browse View — Inline Proportional Crimson Bars + `List | Map` Toggle

1. **Replace redundant empty chrome with a Leech-style Hero Summary Band (borderless on canvas):**
   - Left: **`mixed_browse.zip`** (`15 pt` Semibold) + **`82.9% saved`** (`28 pt` New York Display Serif, `#f4eae4`) alongside `2.1 KB → 359 B` (`12 pt` tabular sans) and `5 items · 0 ms` (`11.5 pt` bone at `0.62` alpha).
   - Right: Borderless **`List | Map`** segmented toggle (`#1a1416` track, `#513339` active pill) + clean `Filter entries (⌘F)` input (borderless tonal well lighting to `#98515a` hairline only on focus!).
   - Beneath summary: **Leech-style `8 pt` capacity/ratio tube** (`#1a1416` track, `radius: 4 pt`, NO border) showing **packed bytes (crimson `#d8152d`) vs space saved (warm dark slate `#3a2d30`)** — immediately visual at a glance!
2. **`List` view upgrade (no gridlines, alive proportions):**
   - Drop harsh horizontal gridlines and vertical header ticks; bump row height from `24 pt` → **`30 pt`** (comfortable for CJK + icons + warning chips) and font to **`12.0 pt`** (sans tabular digits for sizes, mono for paths).
   - Under every row's `PATH` column (or as a subtle left-aligned horizontal wash behind the row), draw Leech's **`2 pt` proportional crimson underline** scaled to `entry.size / maxEntrySize` (`#915b62` idle, `#ff4654` selected, `#ff5c67` dashed/tinted if Zip Slip unsafe).
   - **Adaptive empty columns:** When the format/backend doesn't report per-entry `packedSize` (like streaming tar or some zip reads), gracefully **hide/collapse `PACKED` and `RATIO`** instead of filling 40% of the table with `—` dashes! Show a single compact `SHARE` column (`%` + mini bar) instead.
   - Replace raw `⚠ SLIP` text with a clean tinted pill (`rgba(255, 92, 103, 0.14)`, `#ff7579` text, `11 pt` Semibold, no harsh full-width box border).
3. **`Map` view (optional toggle — signature Leech wow moment):**
   - Interactive squarified treemap of archive entries where **tile area = uncompressed entry size** and **liquid fill level = packed ratio / compressibility** (full dark glass = 0% saved; bright crimson liquid meniscus = high savings; crimson warning rim = Zip Slip path).
   - Clicking a folder zooms in using Leech's `0.55 s` quartic ease-out (`1 - (1 - t)^4`); hovering stirs the meniscus and previews path/size/ratio in the calm `11.5 pt` footer bar.
   - **Performance note:** Render all tiles as a single custom `NSView` + Metal instanced/quad pass (or CoreGraphics/Metal hybrid); zero AppKit subviews per file, so even 10,000-entry archives stay at 60 fps during transitions and 0% CPU when still.

### 5.3 Animated Compression Ratio Delta (Before → After)

On job completion in either view:
1. Smoothly roll the **New York Display Serif** hero metric from input size (`2.1 KB`) to packed size (`359 B`) over `~0.6 s` (`1 - exp(-dt * 6.0)`), while a second muted line or chip fades in **`−82.9%`** / **`1.7 KB saved`**.
2. Drain the liquid bar from `100%` (input) down to `packed / input` (output), leaving a translucent dark obsidian ghost trail representing the **reclaimed bytes** — visually intuitive and deeply satisfying!
3. If an archive expands (`ratio < 0%`, e.g., compressing `.mp4` with gzip), show `+1.4% larger` calmly in warm amber (`#f5a524`) with a one-click hint (`Try Store mode`).

### 5.4 Living Liquid Blood-Pulse Shader Upgrade (`bld_shaders.metal`)

Keep `BldShaderUniforms` compact and backward-compatible (extend with a small trailing wave struct or second buffer if needed), and apply these five Leech shader upgrades:

1. **Kill the giant flat neon-green completed bar:**
   - Replace `state_done` full emerald slab (`#34c77b` filling 100% of bar) with a **calm dark obsidian + deep wine-crimson vessel** (`kLiquidDeep → kLiquidRich`) carrying a **subtle left-to-right emerald specular glint** (`#34c77b` at `0.15–0.22` alpha peaking near the top rim and decaying over `0.9 s`), plus a crisp `6 pt` `#34c77b` status dot beside bone text (`"5 entries loaded"` / `"Archive verified"`). Brand coherence stays 100% obsidian + blood-red!
2. **Dual-octave rotated gradient-noise caustics & depth clouds:**
   - Only enable when `vp.y >= 16.0` (`smoothstep(9, 34, small)`). Rotate second octave via `0.8x + 0.6y, 0.8y - 0.6x` matrix so large bars/tiles never expose square value-noise grids; drift slowly on the wrapped `8.0 s` clock.
3. **True vertical text-legibility dark band:**
   - Darken the middle horizontal text band by `1 - 0.54 * smoothstep(0.16, 0.34, uv.y) * (1 - smoothstep(0.72, 0.98, uv.y))` so `11.5–12 pt` bone status text keeps **>7:1 contrast** even over blazing `#ef2430` crimson crests.
4. **Top glass reflection + air glow + active bubbles:**
   - Add faint warm-rose glass sheen `exp(-p.y / 5.0)` along the top rim, soft crimson air-glow bleeding ahead of the advancing meniscus (`exp(-ahead / 8.0)`), and 3–5 subtle rising bubble rings **only while `velocity > 0.03`** (real I/O motion, quiet when idle!).
5. **Merge idle `"Ready"` bar into the CTA or collapse when idle:**
   - When idle (`!busy && mode == 0`), **do not show an empty black `"Ready"` pill directly beneath `Compress` above a second `"Ready"` footer**. Either let the `Compress` button itself *become* the living liquid progress vessel during execution (like a unified tactile action bar!), or expand a sleek `10–14 pt` liquid ribbon smoothly during active compression and collapse back cleanly once acknowledged.

### 5.5 Tactile Control Upgrades (No Vibe-Coded Stock Chrome)

- **Custom `BldTactileSlider`:** Recessed `4 pt` obsidian groove (`#1a1416`, subtle inner top shadow), filled span rendered with crimson gradient (`#5a0714 → #d8152d`), warm bone `#f4eae4` rounded capsule thumb (`14 × 18 pt` or `16 pt` circle with subtle `0 2px 6px rgba(0,0,0,0.5)` drop shadow + `1 px` top specular sheen), crisp snap animation across the 6 stops (`Store`, `Fastest`, `Fast`, `Normal`, `Better`, `Ultra`) in **`11.0 pt`** labels aligned to exact tick centers.
- **Top-left brand posture (matching Leech's `BUTTONS_W` header):** Put macOS traffic lights + crisp `22–24 pt` New York Bold `bld.` wordmark (with tiny procedural blood-drop glyph or `#d8152d` period) on one calm row, and **borderless** tonal `Browse` / `Logs` controls on the right.
- **Unified Compress View alignment grid:** Single `20 pt` left/right outer inset, consistent `2-column` form grid (`82 pt` right-aligned labels OR crisp `11.5 pt` stacked labels — pick one and stick to it!), and sleek custom checkboxes (`16 pt`, `radius: 4.5 pt`, `1 px #726065` idle → filled `#d8152d` with warm bone checkmark).
- **Calm Logs Drawer:** Drop the outer `1 px` border (separate from main content by a soft `#0b0809` shadow seam + `1 px rgba(244,234,228,0.06)` top hairline!), style `All | Warn | Err` as a borderless `#1a1416` / `#513339` segmented track, render logs at **`11.5 pt` mono with `17 pt` line height** and a **fixed `72 pt` timestamp column** so continuation `exec:` lines align cleanly under the message body rather than under timestamps! Color-dim timestamps (`0.45`), flags/paths (`0.72`), body (`0.90`), and tags (`[OK]` soft sage `#57c98d`, `[CMD]` warm rose `#ff988a`, `[WARN]` `#f5a524`, `[ERR]` `#ff5c67`).

---

## 6. Concrete Implementation Checklist (Priority Order)

1. **Legibility pass (highest ROI, zero risk):** Raise every `9.0 / 9.5 / 10.0 / 10.5 / 10.8 pt` font in `shim_gui.m` to **`11.0 pt` minimum** (`11.5–12.0 pt` logs & table rows, `12.5–13.0 pt` controls, `22–26 pt` New York `bld.`, `28–34 pt` New York hero bytes). Switch numeric columns to `monospacedDigitSystemFontOfSize:`.
2. **De-border & tonal elevation pass:** Strip `1 px` borders off buttons, segmented tracks, pills, progress trough, table scroll container, and logs drawer. Keep at most 1–2 bordered elevated surfaces; add `0.5–1 px` top inner specular hairline (`rgba(244,234,228,0.07)`) + soft surface contrast (`#0b0809 → #120d0f → #1a1416 → #2a2123 → #513339`).
3. **Kill neon green completion slab + remove duplicate `"Ready"`:** Restyle `state_done` in `bld_shaders.metal` to deep crimson/obsidian glass with subtle emerald specular sweep + small status dot; fold/collapse the idle `"Ready"` pill into the primary `Compress` action or show it only during/after jobs.
4. **Custom `BldTactileSlider` & unified alignment grid:** Replace raw `NSSlider` white thumb / flat gray track with obsidian groove + crimson gradient fill + warm bone thumb + `11 pt` aligned labels; fix disabled AES-256 label-vs-caption opacity inversion; clean up `ZIP ⌃⇧Z` shortcut chip formatting.
5. **Alive data visualization:**
   - Compress view: staged proportional bar + squarified mini-treemap colored by compressibility + animated New York byte total.
   - Browse view: borderless hero savings band + `8 pt` ratio tube + `2 pt` inline row proportion bars + collapse empty `PACKED`/`RATIO` columns + optional `List | Map` archive treemap toggle.
   - Animated before→after compression delta with spring drain (`k = 46`, `c = 8`).
6. **Shader & idle-CPU polish:** Add shallow-water 3-mode wave physics, dual-octave rotated caustics, `1 - 0.54 * textBand` readability band, rising bubbles gated on `velocity > 0.03`, IGN dithering, and stop the `60 fps` `NSTimer` whenever `moving == false`.
7. **Logs drawer polish:** Fixed timestamp gutter aligning continuation `exec:` lines, `11.5 pt / 17 pt` leading, semantic dimming, borderless segmented filter pill, and move `⌘L` trigger cleanly into the top bar or drawer header so ownership is unmistakable.

---

## References Examined
- Local clone: `/tmp/leech-ref` (`look.blood`, `liquid.blood`, `map.blood`, `flow.blood`, `app.blood`, `main.blood`, `shots.blood`, `site/style.css`, `site/map.js`, `README.md`)
- Leech screenshots: `/tmp/leech-ref/docs/leech.png`, `/tmp/leech-ref/site/trace.png`
- Current `bld` screenshots:
  - `/Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_compress_r2.png`
  - `/Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_browse.png`
  - `/Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_logs_r2.png`
- Read-only `bld` checks: `/Users/swap/Developer/bld/native/shim_gui.m`, `/Users/swap/Developer/bld/native/bld_shaders.metal`
