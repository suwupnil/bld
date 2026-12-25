# `bld` Design & Motion Rulebook

> Synthesized for `bld` (native macOS **AppKit + Metal**, **obsidian + crimson**, **Operate** mode utility) from local installed skills (`impeccable` v4.13.1, `ui-ux-pro-max`, `motion-design`), external design-engineering guides, Apple macOS HIG, and visual inspection of the Round 2 baseline (`gui_compress_r2.png`, `gui_browse.png`, `gui_logs_r2.png`).

---

## 1. Recommended External UI & Motion Skills (Verified)

Do **not** install third-party packages automatically. Reference these curated guides/skills (or ask the user before running any `npx skills add` command):

| Name / Skill | Registry / Verified URL | Core Value for `bld` |
|---|---|---|
| **Emil Kowalski Skills** (`emilkowalski/skills`) | https://skills.sh/emilkowalski/skills | Animation craft (`emil-design-eng`, `review-animations`, `apple-design`, `gestures`, `break-ui`). Enforces `ease-out` entrances, crisp <300 ms timings, interruptibility, and spring physics. |
| **Impeccable** (`pbakaus/impeccable`) *(installed locally v4.13.1)* | https://skills.sh/pbakaus/impeccable · https://impeccable.style | Design-director workflow (`critique`, `polish`, `animate`, `distill`), craft floor, anti-AI-slop rules, Operate-mode restraint. |
| **User Interface Wiki** (`raphaelsalaja/userinterface-wiki`) | https://skills.sh/raphaelsalaja/userinterface-wiki · https://userinterface.wiki | 150+ concrete UI/UX rules: tabular figures, balanced headings, Laws of UX (Fitts, Hick), component presence & audio/tactile feedback. |
| **Anthropic Frontend Design** (`anthropics/skills` — `frontend-design`) | https://skills.sh/anthropics/skills | Forces explicit aesthetic commitment (obsidian/crimson precision instrument) over generic SaaS/form defaults. |
| **Make Interfaces Feel Better** (`jakubkrehel/make-interfaces-feel-better`) | https://github.com/jakubkrehel/make-interfaces-feel-better · https://jakub.kr/writing/details-that-make-interfaces-feel-better | Concentric border radii, optical icon alignment, interruptible transitions, 10%-speed animation debugging. |
| **LottieFiles Motion Design Skill** (`lottiefiles/motion-design-skill`) | https://github.com/lottiefiles/motion-design-skill | Universal UI timing, easing, staging, anticipation, and state-transition choreography. |
| **Animations on the Web / Essays** (Emil Kowalski) | https://animations.dev · https://emilkowal.ski · https://emilkowal.ski/ui/7-practical-animation-tips | Easing decision flowchart (`ease-out` enter, `ease-in-out` morph, gentle `ease` hover), snappy spring tuning, CSS/bezier curves. |
| **Invisible Details of Interaction Design** (Rauno Freiberg) | https://rauno.me/craft/interaction-design · https://rauno.me | **Frequency × Novelty** rule (never slow down high-frequency actions with flourishes), spatial continuity, momentum physics. |
| **Apple Human Interface Guidelines (macOS)** | https://developer.apple.com/design/human-interface-guidelines | SF Pro optical sizing, semantic Dark Mode colors, vibrancy/materials (`NSGlassEffectView` on macOS 26+ — avoid glass-on-glass), Reduce Motion. |

### Distilled Rules from Installed Local Skills
- **`impeccable` (`craft-floor.md`, `operate.md`, `animate.md`)**: `bld` is an **Operate** surface — familiarity, scanability, and precision beat spectacle. Zero kicker/eyebrow labels, zero nested cards, zero gradient text, zero emoji/Unicode standing in for icons (use **SF Symbols** in one consistent stroke weight). Declare elevation **once** (tonal lift + subtle top specular edge, not a `1px` bright border + wide shadow). Hover motion moves an inner surface, never shifting layout bounds/pointer targets. Theme *every* native surface (focus ring, selection highlight, scroller, caret, tabular digits).
- **`ui-ux-pro-max` (`pro-rules.md`, `quick-reference.md`)**: WCAG AA contrast **≥4.5:1** for all normal text (**≥3:1** large text & meaningful icons/control boundaries). Color is never the sole status indicator (pair icon + label). Exits are **60–70% of enter duration**. Staggers cap at **30–50 ms/item**. Every animation is interruptible and never blocks input. Always honor macOS Reduce Motion.
- **`motion-design` (`SKILL.md`, adapted from video → interactive app)**: Keep palette tokens centralized; **one accent color** (crimson) means something (active state, action, danger, saved ratio glow) — if everything is crimson, nothing is. Drive glow from **state** (drag proximity, compression progress, saved bytes), not idle looping timers. Velocity drives secondary liquid response (`v = value(t) - value(t-1)`). Compress video-length reveals (0.8 s) down to Operate-mode speed (120–320 ms).

---

## 2. Dark-Mode Obsidian & Crimson Material System

Pure black (`#000000`) crushes contrast and causes optical halation (white text bleeding). Build depth through **tonal luminance steps + 1px specular top hairlines**, not stacked boxy strokes or heavy drop shadows (which disappear on dark canvases).

| Layer | Role | Target Luminance / Recipe | Edge Treatment |
|---|---|---|---|
| **Level 0** | Deep obsidian canvas (Metal backdrop) | `#0C0B0E`–`#100E12` + subtle ambient radial crimson warmth (low alpha, state-driven) | Seamless; optional faint film dither (no banding) |
| **Level 1** | Recessed control well / primary surface | `#151418`–`#18161C` (or `NSGlassEffectView` on macOS 26+ — never glass-on-glass) | Top hairline `white @ 6–8%`, bottom seam `black @ 40%`; NO full bright outline |
| **Level 2** | Floating sheet / active control / popover / drawer | `#1E1C22`–`#221F27` | Top specular `white @ 9–12%` + offset soft shadow (`y: 6, blur: 18, black @ 35%`) |
| **Level 3** | Pressed / selected row / active pill / tooltip | `#292630` or crimson-tinted wash `crimson @ 12–16%` | Inset top `crimson @ 22–28%` only when focused/active |

**Color Budget (60–30–10):**
- **60%** Obsidian surfaces (Levels 0–2).
- **30%** Neutral ink & quiet chrome: primary text `#ECEAF0` (`~88–92%` white, never harsh `#FFFFFF` for prose), secondary text `#B4B0BC` (**verify ≥4.5:1** on Level 1/2), muted meta `#8F8A99` (**verify ≥4.5:1** if readable text; never dim charcoal-on-charcoal).
- **10%** Crimson focal accent:
  - **Solid CTA / fill**: rich desaturated blood-crimson `#C81E32` → `#A81628` subtle top-to-bottom vertical sheen + `1px` inset top specular `rgba(255,190,195,0.28)`.
  - **Crimson small text / badges / alerts**: luminance-lifted rose-crimson `#F4707C`–`#FB828C` so text clears **≥4.5:1** contrast on obsidian.
  - **Ambient glow**: driven by state (`dragHover`, `compressProgress`, `completionBloom`), never an idle neon halo.
  - **Success / completion**: warm bone-white, champagne-gold, or muted crimson-ember glow — **NO neon green bars** that break the obsidian + crimson world.

**Concentric Corner Radii** (Jakub Krehel):
- Always maintain `outerRadius = innerRadius + padding`. Example: outer panel `R = 16 pt`, `padding = 6 pt` → inner pill/button `R = 10 pt`; outer pill track `R = 10 pt`, `padding = 3 pt` → thumb `R = 7 pt`. Never assign the same radius to parent and child.

**Native Glass Note:** On macOS 26+ (this host runs macOS 27.3), `NSGlassEffectView` / `NSGlassEffectContainerView` are available natively for floating toolbars/segmented pills. Follow Apple HIG: **never nest glass on glass**. Provide an opaque/Metal-tinted fallback if the deployment target supports earlier macOS versions.

---

## 3. Hard Minimum Font Sizes & Optical Type Scale (macOS AppKit `pt`)

Apple's macOS HIG sets default body at `13 pt` with a `10 pt` absolute floor — **for `bld`, `9–11 pt` prose/labels are banned.** Users read dark crimson-on-obsidian from arm's length; dark backgrounds make small light strokes look thinner/fuzzier unless sized cleanly.

| Role | Size (`pt`) | Weight / Face | Tracking | Font API / Features | Hard Rules |
|---|---|---|---|---|---|
| **Hero Metric** (saved `%`, total size, live progress `%`, ETA) | **30–46 pt** | Semibold / Bold · SF Pro Display (or tight display serif only for `bld.` wordmark) | `-0.025 em` to `-0.03 em` | `monospacedDigitSystemFont(ofSize:weight:)` | Tabular figures (`tnum`) mandatory so live numbers never jitter horizontally. Max 1 hero metric per view. |
| **View Title / Archive Name** | **18–22 pt** | Semibold · SF Pro Display / Text | `-0.015 em` | `systemFont(ofSize:weight: .semibold)` | One clear anchor per view (e.g., `mixed_browse.zip`). |
| **Primary CTA & Section Header** | **15–17 pt** | Semibold · SF Pro Text | `-0.005 em` | `systemFont(ofSize:weight: .semibold)` | Primary CTA (`Compress`, `Extract All`) reads effortlessly at 15–16 pt; drop weight 1 step vs light mode if halation appears. |
| **Controls, Table Rows & Inputs** | **13–14 pt** | Regular (rows) / Medium (controls, buttons, pills) · SF Pro Text | `0` | `systemFont` + `monospacedDigitSystemFont` for numeric columns | **Absolute minimum for any interactive control, row path, or button label.** |
| **Helper / Meta / Caption / Footer** | **12 pt** (hard floor!) | Regular / Medium · SF Pro Text | `+0.005 em` | `systemFont(ofSize: 12)` | **Hard floor: zero `9–11 pt` text anywhere in prose, hints, slider ticks, flags, or log text.** |
| **Code / Paths / Log Lines / Flags** | **12–13 pt** | Regular / Medium · SF Mono | `0` | `monospacedSystemFont(ofSize: 12–13, weight: .regular)` | Use mono **only** for data, archive flags, hashes, sizes, and log lines — never as a decorative "hacker" costume. Line height `1.4–1.5`. |
| **Micro Decorative Badge (`SLIP`, `.zip`)** | **12 pt** | Semibold · SF Pro Text | `+0.02 em` | Uppercase only for short ≤6-char flags | Even compact flags stay ≥12 pt with ≥4.5:1 foreground contrast and an SF Symbol icon. |

**Optical Alignment Rules:**
- Pair icons with visible text using SF Symbols sized to match cap-height (`symbolConfiguration` matched to font point size + weight); optically nudge asymmetric symbols (arrows, triangles, play/warning glyphs) by `0.5–1 pt` so visual mass centers cleanly.
- Drop checkbox/control body weight from Medium → Regular when small text sits on obsidian to prevent stroke blooming.

---

## 4. Anti-Vibe-Code Ban List (Derived from Round 2 `bld` Screenshots)

Every item below was observed directly in `gui_compress_r2.png`, `gui_browse.png`, or `gui_logs_r2.png` and **must be removed or redesigned**:

| # | Banned Pattern | Where Observed in Round 2 | Required Replacement |
|---|---|---|---|
| 1 | **Stacked boxy `1px` outlines** (card-in-card-in-border) | Compress: outer card wrapping 3 bordered `NSTextField`s + dashed dropzone + bordered `.zip` pill + bordered `Ready` bar + bordered `⌘L`. Browse: Zip-Slip box directly above bordered table box. Logs: box holding segmented box holding 3 bordered buttons. | Tonal obsidian steps (Level 0 → 1 → 2) + whisper-soft `white @ 6–8%` **top specular hairline** only. Eliminate outer redundant wrapper strokes; use whitespace and alignment to group. |
| 2 | **Redundant "Ready" pills & duplicate status copy** | Compress: `"Ready"` appears in a full-width pill right under `Compress` **and** again in the bottom-left footer (`Ready` + `⌘L`). Browse/Logs: `"5 items"` in header + neon green `"5 entries loaded"` full-width bar + `"Opened ... (0ms)"` footer. | **Single** concise status line or integrated progress state. When idle, show zero "Ready" banner — let the primary CTA and staged summary speak for themselves. |
| 3 | **Dashed HTML dropzone rectangle** | Compress: `1px dashed` web-tutorial box with `"Drop files or folders to compress / or drop an archive to browse · Click to choose..."` and a floating `.zip` pill. | Full-surface subtle luminous well with crisp SF Symbol icon, concise primary invitation, and **magnetic crimson meniscus/border glow** when dragging files over (plus live staged-file list / proportional size map once populated). |
| 4 | **Flat neon rectangle CTAs & clashing status bars** | Compress/Browse: flat bright solid-red full-width `Compress` / `Extract All` rectangle. Browse/Logs: **full-width radioactive green `5 entries loaded` pill** violating the obsidian + crimson identity. | Sculpted obsidian-crimson CTA: subtle vertical crimson gradient, `1px` top specular highlight, soft directional shadow, spring press detent. **Ban neon green bars entirely** — report completion via crimson-ember/bone-white micro-status or inline hero metric transition. |
| 5 | **Dead empty `—` table columns** | Browse/Logs: `PACKED` and `RATIO` columns render `—` on **every single row**, wasting ~30% width on visual noise. | Hide/collapse unavailable columns dynamically, or populate real per-entry packed/ratio values (e.g., from libarchive / zip central directory). Replace dead whitespace with a **live proportional crimson size bar** in the size column. |
| 6 | **Cramped toolbars & orphaned action rows** | Browse: `Extract All`, `Extract Selected`, `Test Integrity`, `Add Files...` crammed top-left with dead space to the right while `← Compress` & `Logs` sit top-right; no harmony with centered `bld.` wordmark or macOS traffic lights. | Unified macOS titlebar zone with generous spacing, clear left/center/right anchors aligned with traffic lights, one primary action, secondary actions grouped cleanly, and icon+label consistency. |
| 7 | **Unreadable tiny / low-contrast prose & disabled controls** | Compress: `AE-2 AES-256 · stock unzip cannot decrypt` micro-text, tiny slider ticks (`Store`–`Ultra`), dim charcoal `"Use AES-256 encryption"` checkbox nearly invisible on dark well. Logs: cramped gray timestamps flush against window bottom. | Hard **12 pt floor** everywhere, ≥4.5:1 contrast on active/readable text; disabled controls stay legibly muted (not invisible — ≥3:1 with clear visual cue). Generous `12–16 pt` inner padding in Logs drawer; color-coded severity glyphs (`SF Symbols`) not bare `[INFO]`/`[OK]` wall of text. |
| 8 | **2018 HTML-form label grid & bright competing meta tags** | Compress: `Format: [select]`, `Split: [input]`, `Password: [input]`, `Repeat: [input]` right-aligned grid; bright red `deflate · -6` competing with the CTA; stark pure-white un-styled slider knob dot. | Progressive disclosure (reveal Password/Repeat/Split/AES smoothly when toggled/needed, or compact grouped rows with clean labels), muted mono metadata (`deflate · -6` in secondary tint, NOT primary CTA crimson), custom tactile machined slider knob with detent glow. |
| 9 | **Unicode/text pseudo-icons & un-anchored drawer controls** | Browse: bare `Δ` / text arrows (`↗`, `←`) instead of SF Symbols. Logs: `⌘L` toggle button stranded in the middle bar between green pill and Logs panel. | Crisp vector SF Symbols matching stroke weight and cap height; drawer toggle visibly paired with the header/footer control cluster it owns with active highlight state. |

---

## 5. Motion & Interaction Choreography Spec (AppKit + Metal)

**Guiding Principle (Rauno × Emil × Apple HIG):** Match **Frequency × Novelty**. High-frequency clicks (`⌘L`, filter, checkboxes) snap fast (≤150 ms). Reserve expressive springs and Metal shaders for meaningful transitions: drag-over, mode morph, compression progress, and completion.

### 5.1 Shared Spring & Easing Tokens (`MotionTokens`)

Use `CASpringAnimation` for physical UI objects (knobs, pills, drawers, scale detents) and `CAMediaTimingFunction` for opacity/color/mask tweens. **Never use linear easing for starts/stops** (linear only for continuous drift, progress rate, or spinning).

| Token | Curve / Spring (`mass` / `stiffness` / `damping`) | Approx. Duration | Use |
|---|---|---|---|
| `detentPress` | `mass: 0.7, stiffness: 420, damping: 28` | ~110–140 ms | Button press scale (`0.985` → `1.0`), checkbox snap, hover inner sheen |
| `pillSlide` | `mass: 0.8, stiffness: 320, damping: 26` | ~180–220 ms | Animated segmented pill indicator (`All \| Warn \| Err`, Compress ↔ Browse pill, slider tick snap) |
| `panelMorph` | `mass: 0.9, stiffness: 210, damping: 24` | ~280–340 ms | Compress ↔ Browse layout transition, progressive disclosure (Password/AES/Split expand), Logs drawer slide |
| `magneticPull` | `mass: 0.6, stiffness: 260, damping: 20` | Live tracking | Dropzone/card subtle attraction & specular rim tracking during file drag-over |
| `bloomSettle` | `mass: 1.0, stiffness: 150, damping: 18` | ~420–520 ms | Single hero completion bloom (crimson ember pulse → calm obsidian rest) |
| `easeOut` | `cubic-bezier(0.16, 1, 0.3, 1)` | 180–260 ms | Entrances, fade-in + 6 pt rise, list reveal |
| `easeIn` | `cubic-bezier(0.6, 0, 0.9, 0.35)` | 120–160 ms | Exits (always ~60–70% faster than entrance) |
| `easeInOut` | `cubic-bezier(0.65, 0, 0.35, 1)` | 200–280 ms | Crossfades, border/glow tint shifts, filter bar reflow |

### 5.2 Concrete Interaction Behaviors

1. **Hover & Press Detents (Zero Layout Shift)**
   - Hover subtly lifts internal highlight opacity (`white @ 0 → 5%`, inner specular edge `+4%`) in `140 ms` `easeOut`. Keep hit frames static so pointers never slip off edges.
   - Press compresses inner visual layer to `scale(0.985)` + deepens shadow offset (`y: 6 → 2`) on `detentPress`; release springs cleanly back. Always interruptible if released mid-flight.
2. **Animated Segmented Pills (`All | Warn | Err`, Mode Switcher, Compression Levels)**
   - One sliding rounded indicator layer moves behind the active segment using `pillSlide` spring on `position`/`bounds`. Text color crossfades (`150 ms`). Never snap/swap background fills abruptly.
   - Compression slider knob snaps magnetically to discrete detents (`Store` → `Ultra`) with `pillSlide` spring and subtly warms the crimson track fill behind the knob as ratio intensity increases.
3. **Magnetic Drag-Over Physics**
   - On `draggingEntered`, dropzone well blooms smoothly with a crimson inner rim and shifts `2–3 pt` toward cursor vector (clamped, damped via `magneticPull`), while the Metal shader subtly raises meniscus energy around the pointer's normalized coordinates.
   - On `draggingExited`, spring settles back to neutral obsidian (`220 ms`). On `performDragOperation`, staged items cascade in with staggered reveals and the dropzone contracts seamlessly into the staging summary.
4. **Morphing Compress ↔ Browse Layout**
   - Shared header anchor (`bld.` wordmark + active mode pill + `Logs` toggle) stays **locked in place** — zero jump.
   - Switching modes uses `panelMorph`: outgoing content crossfades + slides `8 pt` opposite navigation direction (`easeIn`, `140 ms`), incoming content arrives (`easeOut`, `240 ms`) with animated window height/container resize via `NSAnimationContext` (non-blocking).
5. **Liquid Meniscus Velocity Response (Metal Shader)**
   - Feed the Metal fragment shader real smoothed progress `p`, drag velocity `v = (p - prevP) / dt` (or pointer velocity during drag-over), and amplitude clamped to safe bounds so it never flashes or strobes.
   - Idle state: calm, barely-perceptible deep obsidian breathing + ultra-subtle dither (prevents 8-bit gradient banding).
   - Active compression: liquid crimson horizon rises with `p`; higher velocity ripples the meniscus crest slightly and lifts specular edge glow; as throughput settles, wave damps organically back to laminar stillness.
6. **Staggered Entry Reveals**
   - When loading archive rows or staged files, reveal up to the first **8 visible rows** with `30–40 ms` stagger per row (`alpha: 0 → 1`, `translateY: 6 pt → 0`, `easeOut`, `220 ms`). **Cap total stagger ≤ 320 ms**; rows past 8 appear immediately so large archives never feel slow. Keep rows interactive from frame 0.
7. **Logs Drawer Slide & Filter Reflow**
   - `⌘L` slides the Logs drawer vertically (`panelMorph`, `260 ms` open / `180 ms` close `easeIn`) with opacity crossfade and hairline divider fade. Switching `All | Warn | Err` slides the pill and crossfades log rows without resizing/jittering the window.
8. **Completion Bloom (Single Hero Moment)**
   - When compression/extraction finishes, emit one restrained crimson-ember radial bloom (`bloomSettle`, `~450 ms`, opacity peaks gently and returns to calm ambient warmth), morph the primary button/progress bar back to resting state with an SF Symbol checkmark, and roll the hero saved-% metric with tabular digits. **Zero neon green confetti or persistent flashing.**
9. **Debugging Rule**: Review transitions at **10% speed** (temporary time-dilation flag or Core Animation speed `0.1`) to catch clipping, misaligned radii, opacity lingers below `0.2`, or snap glitches before shipping.

### 5.3 Reduce Motion & Accessibility Fallback
Always check `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` (and observe `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`):
- **Disable**: magnetic cursor parallax, spring overshoot/bounce, vertical slide/scale transforms, wave ripple oscillation in the Metal meniscus, and staggered row delays.
- **Preserve** (meaningful state clarity): instant or gentle `120–160 ms` opacity crossfades, crisp fill-level progress rise (flat meniscus, no sloshing), static active pill highlight, and subtle static glow shift on drag-over / completion.
- Respect macOS **Increase Contrast** (`accessibilityDisplayShouldIncreaseContrast`) and **Reduce Transparency** (`accessibilityDisplayShouldReduceTransparency`) by raising hairline/text luminance and swapping translucent glass panels to solid Level 1/2 obsidian.
- Full keyboard navigation (`Tab` order matches visual order, visible crimson/white focus ring ≥3:1 contrast, `Esc` dismisses drawer/modal/filter, `⌘F` focuses filter, `⌘L` toggles logs, keyboard/button alternative for drag-and-drop).

---

## 6. 10-Point UI Critic Rubric (for `ui-reviewer` / Gemini Helium Low)

Score **each criterion 1–10** from actual rendered screenshots (Compress empty, Compress staged/active, Browse w/ Zip-Slip + Unicode, Logs open). Cite exact view + element for every deduction.

**PASS Bar:** **Average ≥ 8.5 / 10**, **NO single criterion < 7 / 10**, and **ZERO unfixed `HIGH` defects**. Otherwise verdict is **`ITERATE`**.

| # | Criterion | What `10/10` Looks Like | Auto-Cap (`≤ 6`) Trigger |
|---|---|---|---|
| **1** | **Typography & Readability** | Clear scale (`12 pt` floor, `13–14 pt` controls, `15–17 pt` CTA/sections, `30–46 pt` hero metric), tabular numerals on numeric columns/metrics, SF Pro + SF Mono only where purposeful, zero cramped/blurred glyphs. | Any prose/label/tick `< 12 pt` or unreadable low-contrast text (e.g. dim disabled checkbox or footer timestamp). |
| **2** | **Contrast & Dark-Mode Optics** | Non-pure-black obsidian base, off-white primary ink (no harsh halation), all readable text ≥4.5:1, luminous rose-crimson on small red text, crisp Zip-Slip & disabled states. | Any readable text or active icon blends into background or fails ~4.5:1 visually. |
| **3** | **Obsidian + Crimson Identity & Restraint** | Cohesive 60–30–10 obsidian/neutral/crimson balance; crimson highlights actions, active states, danger, and saved ratio; calm atmospheric restraint. | Any clashing neon green/rainbow bar or excessive red chrome competing with the primary CTA. |
| **4** | **Depth & Anti-Boxiness (No Vibe-Code)** | Tonal Level 0→2 layering + subtle `1px` top specular edges + concentric radii; zero nested card borders, zero dashed HTML dropzone, zero flat Bootstrap rectangles. | Visible stacked `1px` box-on-box outlines, dashed web dropzone, or flat neon rectangle CTA. |
| **5** | **Visual Hierarchy & Focus** | Eye lands immediately on primary action/hero metric, one clear focal point per view, progressive disclosure hides secondary options until needed, zero duplicate chrome. | Duplicate status labels (e.g., two `"Ready"` strings or triple item-count banners). |
| **6** | **Alive Feel & Data Visualization** | Subtle Metal obsidian/crimson atmosphere, tactile slider/knob, live proportional crimson size bars/map (staged files & archive entries), meaningful empty state. | Dead empty `—` columns filling the table or flat lifeless static form appearance. |
| **7** | **Layout, Spacing & Traffic-Light Harmony** | Generous margins & inner padding, balanced negative space, crisp alignment across titlebar/traffic-lights/header/toolbar/content, zero clipping or awkward empty right gaps. | Misaligned header controls, cramped toolbar cluster, or text flush against window/panel edges. |
| **8** | **macOS Native Polish & Iconography** | Feels unmistakably native macOS (AppKit/SF Symbols/consistent strokes), proper shortcut styling, cohesive drawer toggle placement, zero raw Unicode pseudo-icons. | Mixed/bare Unicode arrows/triangles (`Δ`, `↗`, `←`) standing in for vector icons, or stranded drawer toggle chrome. |
| **9** | **Motion & Interaction Readiness** | Inspectable states clearly support fluid transitions: pill track for sliding selection, clear hover/pressed/active/disabled distinctions, shared anchored header, non-jarring drawer anatomy (note: verify motion in video/filmstrip or 10% check when available). | Abrupt/disconnected states, missing focus/disabled clarity, or layout elements whose bounds would jump on transition. |
| **10** | **Edge Cases & Safety Clarity** | Unicode/CJK filenames render cleanly without truncation/overlap, Zip-Slip paths flagged unmistakably (SF Symbol + label + luminance-lifted crimson, never color alone), Logs readable with clear severity separation and padding. | Broken CJK rendering, missed/unclear Zip-Slip warning, or cramped unpadded raw log wall. |

### Reviewer Output Checklist
- List every screenshot inspected (`Screenshot: <abs path> | <=10 words`).
- Include the **10-row Scores Table** (`1–10` + 1-line pixel evidence) and computed **Average**.
- Order defects **`HIGH` → `MEDIUM` → `LOW`**, naming exact view, element, and concrete fix.
- Final Verdict: **`PASS`** (Avg ≥ 8.5, min ≥ 7, 0 `HIGH`) or **`ITERATE`**.
