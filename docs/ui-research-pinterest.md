# `bld` UI Redesign — Visual Reference Research (Pinterest / Non-Gated Benchmarks)

> **Owner:** `pinterest-safari` (visual research only; zero source code or git changes).  
> **Scope:** Obsidian + blood-red dark macOS utility aesthetics, high-craft vs. vibe-coded patterns, and concrete visual upgrades for `bld`'s Compress view, Browse drawer, and Logs drawer.

---

## 1. Safari / Pinterest Access Status (Honest Report)

**`pinterest.com` was NOT visited, scrolled, or screenshotted.**

The `safari` MCP tools specified in the brief (`safari_new_tab`, `safari_navigate`, `safari_scroll`, `safari_screenshot`, `safari_read_page`, `safari_extract_images`) are **not mounted/available** in this worker's tool environment. Rather than fabricating Pinterest findings or attempting to scrape/bypass Pinterest login walls or anti-bot gates, this report documents the exact tool unavailability and relies strictly on:

1. **Direct visual inspection** (via `read_file`) of four local screenshots:
   - `bld` Round 2 baselines (`gui_compress_r2.png`, `gui_browse.png`, `gui_logs_r2.png`)
   - Native macOS archive utility benchmark (`ss/keka.png`)
2. **Non-gated design references** gathered via `search_web`:
   - **Raycast** (`raycast.com`, `open-design.ai`, `designmd.me`) — dark obsidian chrome, hairline framing, inset specular highlights, restrained `#FF6363` red punctuation.
   - **Linear** (`linear.app`, `open-design.ai`, `hagicode.com`, `shadcn.io`) — luminance-stepped dark surfaces instead of heavy drop shadows or stacked outlines, translucent white hairlines, single-accent discipline.
   - **Nothing OS** (`github.com`, `rainbrand.com`, `spacemanmeow.com`) — radical monochrome base where red (`#D71921`) serves *only* as a functional signal (active / recording / alert), never decorative wallpaper.
   - **Teenage Engineering / Audio Plugin Hardware Craft** (`blakecrosley.com`, `uifino.com`) — recessed slider troughs, milled detents, micro-alignment pulse, `NSHapticFeedbackPatternAlignment`, tabular mono readouts.
   - **macOS Native Utility Benchmarks**: **Things 3** (layered charcoal depth + editorial SF tracking), **CleanMyMac** (bold hero byte totals + live atmosphere), **IINA** (borderless dark vibrancy), **Transnomino** (tabular mono precision), **Transmit / Fork** (darker sidebar / mid list / elevated floating inspector hierarchy), **Keka** (compact drop target ergonomics), **BetterZip** (multi-pane visual-fatigue cautionary tale), **DaisyDisk & GrandPerspective** (proportional byte-size mapping with small-item aggregation).
   - **Gallery Tag Hubs** (queried for taxonomy/patterns only — individual shots were **not** browsed or screenshotted): `dribbble.com/tags/red-black-ui`, `dribbble.com/tags/macos-ui`, `dribbble.com/tags/dark-ui`, `dribbble.com/tags/dark-red-app`, `dribbble.com/tags/macos-dark`, plus Godly/Awwwards dark minimal curation summaries.
   - **Leech** (`cyriltovena/leech`, summarized on board #4 / `docs/design-spec.md`) as `bld`'s warm-obsidian & blood-red anchor *(deep code/shader study is owned separately by `@leech-study` in `docs/ui-research-leech.md`).*

Screenshot: /Users/swap/Developer/bld/ss/keka.png | Keka compact window and translucent shortcut picker
Screenshot: /Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_compress_r2.png | Current bld compress view baseline defects
Screenshot: /Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_browse.png | Current bld browse drawer neon bar and dead columns
Screenshot: /Users/swap/.gemini/antigravity-cli/brain/0fe4a218-da77-4010-8d31-a0e7d01b1843/gui_logs_r2.png | Current bld logs drawer flat text and tight chrome

---

## 2. High-Craft vs. Generic / "Vibe-Coded" Diagnostic

Comparing Raycast / Linear / Nothing OS / DaisyDisk / Keka directly against the current `bld` Round 2 screenshots exposes the exact split between intentional craft and generic AI-form UI:

| Dimension | High-Craft Dark macOS Utility | Current `bld` Baseline (What Gives It Away) |
| :--- | :--- | :--- |
| **Surface depth** | **Luminance stepping** (`#08090a` → `#0f1011` → `#141516` → `#191a1b` in Linear; `#07080A` → `#0D0D0D` → `#101111` in Raycast) + 1 px top-edge inner specular highlight (`rgba(255,255,255,0.08–0.15)`) and translucent dividers (`rgba(255,255,255,0.05–0.08)`). | **Box soup:** 1 px rounded outlines stacked inside 1 px rounded outlines (panel border → 3 input borders → dashed dropzone border → CTA → bordered `Ready` pill → bordered header/footer pills). |
| **Typography & contrast** | Soft bone/silver primary ink (`#E6E6E6`–`#F7F8F8`, never harsh pure white body) + clear secondary/tertiary drop-off (`#9C9C9D` / `#6A6B6C`), tabular mono for metrics & paths, **1.4×–1.5× line height** in log views, dimmed timestamps. Avoids halation and pure `#000000`. | In **Logs**, timestamps, `[INFO]`, `exec:`, `[OK]`, and payloads share the exact same flat bright ink and tight line height. In **Compress**, disabled `Use AES-256 encryption` sinks nearly invisible into the card while its helper line reads brighter. |
| **Card-less vs. glass cards** | Continuous warm-obsidian canvas where groups align by spacing, indentation, and *at most one* recessed well or frosted sheet. Keka stays compact with zero footer chrome. BetterZip proves too many bordered panes cause dark-mode fatigue. | **Compress** wraps middle controls in a heavy bordered box and adds a **redundant footer bar** plus a **double `Ready` indicator** (once inside a full-width pill under `Compress`, again bottom-left). |
| **Slider / button / drop-zone tactility** | Recessed slider trough (top highlight + bottom dark occlusion), filled active track segment, crisp detent notch & alignment tick, `NSHapticFeedbackPatternAlignment` snap, rapid ~50 ms indicator pulse, double-click reset. Drop zone uses **rim-lit dark glass + subtle radial proximity glow**, never dashed CSS boxes. | Plain gray track with floating, vertically misaligned tick dots beneath it and a bright flat white oval thumb; **dashed HTML-upload dropzone box** with a red-outlined `.zip` pill; flat bright-red full-width `Compress` bar with zero bevel, gradient, or grounding shadow. |
| **Red lighting restraint** | **Nothing OS + Raycast rule:** monochrome obsidian does ~90% of the visual work; crimson signals *focus, active energy, compression progress, destructive/unsafe warnings, and one primary action*. Completion uses bone/silver or subtle warm ember—never competing neon hues. | **Browse & Logs** smash the obsidian-crimson identity with a **loud, full-width neon green `5 entries loaded` Bootstrap-style slab**. On **Compress**, red outlines appear on both `.zip` badge and flat CTA simultaneously. |
| **Data density & honesty** | Every visible column earns its pixels. **DaisyDisk / GrandPerspective** turn byte counts into immediate spatial proportion and aggregate tiny items so noise recedes. | **Browse** dedicates ~35% width to **dead `—` / `—` columns** (`PACKED`, `RATIO`) and prints raw debug timing (`0ms`) in the summary header. |
| **Micro-interaction cues** | Subtle hover wash (`rgba(255,255,255,0.03)`), spring scale `1.0 → 1.01` on drag-over, radial cursor-tracked rim light, 2 px left-edge crimson indicator on selected/flagged rows, floating `Paused / Jump to bottom` chip in logs. | Static uniform borders everywhere; `Browse ↗`, `Logs`, `⌘L`, `Copy Log`, `Save...`, `Clear` all share identical heavy pill outlines regardless of hierarchy. |

---

## 3. Core Visual Language Rules for `bld`

1. **Luminance Over Outlines:** Replace 70%+ of full 4-sided borders with 3 warm-obsidian tonal tiers (canvas, recessed well, elevated glass control) + top-edge specular hairline (`rgba(255,255,255,0.10–0.14)`) and whisper-thin horizontal dividers (`rgba(255,255,255,0.05)`). Leave pure `#000000` unused to prevent OLED smearing and bright-text halation.
2. **Where Crimson Glows vs. Where Obsidian Breathes:**
   - **Crimson glows (≤10% area):** active slider fill + detent spark, primary `Compress` / `Extract All` top-lit surface + restrained ambient halo beneath it, drag-over magnetic rim bloom, live progress meniscus, Zip Slip left-edge 2 px bar + quiet wash (`rgba(216,21,45,0.07)`), and the dot in `bld.`.
   - **Obsidian breathes (≥90% area):** window canvas, format picker, inputs, option list, table body, log body, and *completion state* (never neon green! Use bone/silver ink + muted warm-crimson check or subtle ember fade—keeping total visual DNA cohesive).
3. **Typography Hierarchy & Halation Control:**
   - Hero byte / archive summary totals feel intentional and legible (not buried inside a cramped `11–12 pt` subtitle).
   - Technical fields (sizes, ratios, timestamps, flags, shortcut glyphs `⌃⇧Z`) always use monospaced tabular digits (`SF Mono` / `monospacedDigitSystemFont`).
   - Dim metadata deliberately (`#6A6B6C`–`#8A8F98` equivalent) so filenames, primary controls, and warnings pop without needing louder colors or extra boxes.
4. **Native Window Chrome Discipline:**
   - Leave clean top-left breathing room for macOS traffic lights in the titlebar; keep top-right utility triggers (`Browse`, `Logs`) as quiet borderless/ghost hairline controls—not heavy stacked pills competing with `bld.`.
   - Adopt Keka's translucent dark vibrancy popover for the `Format` shortcut list (`⌃⇧Z`, `⌃⇧7`, ...), keeping shortcut glyphs right-aligned in dimmed mono.

---

## 4. Eight Specific Visual Upgrades for `bld`

### Upgrade 1 — **Eliminate Double `Ready` + Kill the Footer Pill Bar** *(Compress View)*
- **Current defect (`gui_compress_r2.png`):** Shows `Ready` both inside a bordered full-width pill below `Compress` AND bottom-left in the footer, alongside a boxed `⌘L` button.
- **Upgrade:** Delete the redundant pill under `Compress` entirely. Turn the bottom bar into a single quiet, borderless hairline strip (or integrate idle readiness directly into the drop zone hint). Move `Logs` toggle (`⌘L`) strictly to the top-right ghost cluster so it doesn't live in two corners. Use the space freed for vertical breathing room and a tactile progress bar that *only* materializes (replacing or merging with the CTA surface) while compressing/verifying.

### Upgrade 2 — **Replace the Dashed Drop Zone with a Rim-Lit Dark Glass Well (Whole-Window Drop Target)** *(Compress View)*
- **Current defect (`gui_compress_r2.png`):** HTML-style dashed rectangle + loud red-bordered `.zip` chip.
- **Upgrade:** Make the entire window a drop target (like Keka) and restyle the central staging area as a **borderless recessed obsidian glass well** (`1 px` top-edge specular gradient fading downward, subtle dark inner occlusion). On idle, show concise bone copy + muted format extension token (`.zip` in quiet mono, no red outline box). On drag-over, ignite a **radial crimson proximity bloom** along the rim, scale the inner glyph `1.0 → 1.05` with spring easing, and brighten the specular lip. Once files are staged, morph this well into a **compact staged-payload bar** (total size hero metric + file count + subtle proportional crimson segment strip per top item).

### Upgrade 3 — **Hardware-Grade Tactile Compression Slider + Milled Detents** *(Compress View)*
- **Current defect (`gui_compress_r2.png`):** Flat gray track, flat white oval thumb, floating misaligned dots under the bar, weak label hierarchy.
- **Upgrade:** Build a Teenage-Engineering-inspired milled track:
  - Recessed trough with `1 px` bottom-edge dark shadow / top-edge highlight and a **crimson-filled active segment** from `Store` up to the thumb.
  - Crisp **vertical detent notches etched directly along the groove** (zero floating orphan dots), aligning mathematically with `Store · Fastest · Fast · Normal · Better · Ultra`.
  - Tactile metallic-dark or bone-capped thumb with an inset hairline and a razor-thin crimson center indicator line that briefly flashes on detent snap + fires `NSHapticFeedbackPatternAlignment`.
  - Pair the header's `Method: Normal` with right-aligned mono `deflate · -6` in subtle warm-crimson ink; support double-click reset to `Normal`.

### Upgrade 4 — **Flatten Card Borders & Fix Disabled AES-256 Legibility** *(Compress View)*
- **Current defect (`gui_compress_r2.png`):** Nested outer card border + 3 bordered input boxes + flat white checkboxes + nearly unreadable disabled `Use AES-256 encryption`.
- **Upgrade:** Replace the heavy outer rounded border with a **subtle stepped tonal band** (single top/bottom hairline divider, or soft luminance bump with top specular edge). Give `Split / Password / Repeat` recessed borderless wells that reveal a **crimson bottom/focus hairline + tight soft halo** only on focus. Fix disabled `Use AES-256 encryption` contrast so label and helper copy share intentional disabled hierarchy (clearly readable at a glance as *"disabled until password entered"* rather than disappearing into `#1a1416`). Restyle checked ticks with cohesive **crimson fill + crisp bone checkmark** (replacing flat off-gray squares).

### Upgrade 5 — **Give Primary CTAs Depth & Ban Neon Green Completion Bars** *(Compress, Browse, Logs)*
- **Current defect (`gui_compress_r2.png`, `gui_browse.png`, `gui_logs_r2.png`):** Flat neon-red rectangle `Compress` / `Extract All`, plus jarring full-width neon-green `5 entries loaded` bar spanning Browse and Logs.
- **Upgrade:**
  - Style the primary CTA (`Compress` / `Extract All`) as a **deep matte-crimson bevelled surface** (subtle top-to-bottom blood gradient `#d8152d → #9f0e22`, `1 px` top specular edge `rgba(255,255,255,0.22)`, restrained outer ambient shadow) so it reads like milled anodized hardware rather than a flat web `<button>`.
  - **Delete the neon green slab completely.** Replace `5 entries loaded` with a quiet, inline **bone/muted-silver status hairline** (e.g., thin 2 px subtle crimson/bone completion line that settles out, plus crisp inline text `5 entries · 2.1 KB → 359 B · 82.9% saved`). Color belongs exclusively to signal, never a lime banner shouting over an obsidian archive browser.

### Upgrade 6 — **Replace Dead `PACKED` / `RATIO` Columns with Proportional Crimson Size Bars & Header Mini-Treemap** *(Browse Drawer)*
- **Current defect (`gui_browse.png`):** `PACKED` and `RATIO` render `—` across every row (wasting ~35% width), while `0ms` debug timing sits in the summary line.
- **Upgrade:**
  - **Hide empty `PACKED` / `RATIO` columns when format metadata doesn't report per-entry packed size** (or auto-collapse cleanly when all values are unknown, showing them *only* for archives that actually populate them).
  - Reclaim that horizontal space for a **Leech/DaisyDisk-inspired proportional crimson occupancy bar** directly beneath/behind each row's `SIZE` column (translucent warm-crimson bar scaled linearly or sqrt-clamped relative to the largest entry, with a soft trailing edge on hover—giving instant visual mass perception at a glance!).
  - Add a sleek **8–12 px horizontal proportional mini-treemap strip** tucked directly under the `mixed_browse.zip` summary header (contiguous segments colored across 3–4 obsidian-to-blood intensity steps by relative entry size, consolidating tiny tail entries under `<2%` into a quiet muted "other" block à la DaisyDisk; hovering/clicking a segment highlights the corresponding row, and Zip Slip entries show a razor-sharp hatched crimson warning cap).
  - Move `0ms` out of the hero summary into the Logs drawer only.

### Upgrade 7 — **Card-Less Table Hierarchy + Tinted Zip Slip Edge Bars** *(Browse Drawer)*
- **Current defect (`gui_browse.png`):** Heavy outer box around summary header, heavy box around table, heavy bordered toolbar pills.
- **Upgrade:** Remove outer table/header frames in favor of **full-bleed edge-to-edge tonal bands** separated by `rgba(255,255,255,0.06)` hairlines (Transmit/Fork rhythm: slightly darker header chrome, obsidian list canvas, elevated search capsule). Give the Zip Slip banner a refined translucent deep-blood wash (`rgba(216,21,45,0.10)`) with a **left 2 px solid crimson spine** instead of a glowing red outline rectangle. Give each unsafe row (`../evil_escape.txt`, `/etc/passwd_fake`) the matching subtle **2 px left crimson gutter + 5% crimson wash** and crisp muted-coral `SLIP` glyph—instantly scannable without screaming. Keep top action strip calm: one primary crimson `Extract All`, quiet ghost/hairline `Extract Selected`, `Test Integrity`, `Add Files...`.

### Upgrade 8 — **Console-Grade Logs Typography, Semantic Dimming & Live-Tail Chrome** *(Logs Drawer)*
- **Current defect (`gui_logs_r2.png`):** Flat uniform white monospace lines, cramped line spacing, heavy bordered `All | Warn | Err` box and three bordered action buttons (`Copy Log`, `Save...`, `Clear`).
- **Upgrade:**
  - **Enforce 1.45× line height** (`SF Mono`, tabular digits) inside a borderless darker recessed well (`#090708`–`#0b0809` luminance step separating cleanly from Browse without a green slab or heavy rounded card).
  - **3-tier semantic dimming:** timestamps in muted ash (`#6A6B6C`), tag tokens quiet & scannable (`[INFO]` cool-ash, `exec:` dim italic/slate, `[CMD]` bone-dim, `[OK]` soft warm-bone/silver, `[WARN]` muted amber `#fbbf24`-desaturated, `[ERR]` soft coral `#ff7579` with 2 px crimson left gutter), message body in soft off-white (`#d8d2cf`) to kill halation.
  - Replace boxed filter & action pills with a **single sleek hairline header strip**: borderless segmented filter with animated underline/pill indicator showing live counts (`All 9 · Warn 0 · Err 0`), and quiet right-aligned ghost buttons (`Copy`, `Save…`, `Clear`).
  - Add a subtle floating **`Paused · Jump to bottom`** chip in the bottom-right corner whenever the user scrolls up from the tail.

---

## 5. Priority Rollout Order (Highest Visual Impact First)

1. **Remove neon green bar + redundant `Ready` pills + `0ms` summary noise** (instant jump out of "prototype/vibe-coded" feel across all 3 views).
2. **Replace dashed dropzone & box-soup borders** with stepped obsidian luminance + top specular hairlines + radial crimson drag-over bloom.
3. **Add proportional crimson size bars + header mini-treemap** and auto-hide dead `PACKED`/`RATIO` `—` columns in Browse.
4. **Upgrade compression slider** (recessed trough, crimson fill, groove-etched detent notches, haptic snap) + **anodized crimson primary CTA**.
5. **Upgrade Logs semantic dimming, 1.45× line height, count-bearing filter strip, and floating live-tail pill**.
6. **Fix disabled AES-256 readability + crimson checkboxes + clean top-left traffic-light reserve**.
