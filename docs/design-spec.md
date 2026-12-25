/# bld — UI/UX Design Specification & Blood Ecosystem Research

> **Status:** Design Baseline (Synced with Phase 0 `docs/toolchain-report.md`)
> **Target:** macOS 15+ arm64 (Apple Silicon) · Host reference: macOS 27.3 (`blood 0.0.22`)
> **Aesthetic Lineage:** Keka (`ss/keka.png`) compact control ergonomics + WinRAR archive browser utility + Leech (`cyriltovena/leech`) red-and-black obsidian/liquid Metal visual language.
> **Implementation Principle:** **Hybrid AppKit + Metal** — native AppKit controls for text/passwords/accessibility/tables/menus/drag-and-drop, layered cleanly over a lightweight Metal shader backdrop and liquid progress surface. No proprietary icons or verbatim code copied from Leech or Keka.

---

## 1. Research: `cyriltovena/leech` Reference Study

Repository studied via shallow clone (MIT License, Copyright © 2026 Cyril Tovena): `https://github.com/cyriltovena/leech`.

### 1.1 Visual & Motion Language
* **Obsidian-warm palette (not cold `#000`):** Leech uses subtly rose-tinted charcoal/obsidian surfaces (`#0b0809` background, `#1a1416` elevated cards, `#2a2123` hover, `#382c2e` hairline borders) so red accents feel organic and integrated rather than neon-on-black.
* **Bone-white ink:** Primary typography is warm bone (`#f4eae4`) instead of pure `#ffffff`, softening contrast halation on dark glass while preserving >13:1 readability.
* **Layered blood-red accents:** Fresh crimson (`#d8152d`) for primary actions/selection, deeper burgundy (`#4a0410`–`#513339`) for active toggles and shadow depth, and coral/ember highlights (`#ff7579`, `#ff988a`, `#ffa889`) for eyebrows, carets, meniscus rims, and specular edges.
* **Glass-vessel depth & liquid motion:** Inside `liquid.blood`, Leech renders dark translucent glass rectangles whose fill rises/falls using spring-damped waves (3 cosine harmonics + pointer-driven `stir` wake), soft top-edge specular streaks, a thin bright meniscus lip, and additive radial halos (`halo_fs`, 34 pt falloff) strictly on active/high-value regions. Critically, settled surfaces do **not** burn GPU on idle loops.
* **Typography hierarchy:**
  * Display/numeric hero accents use macOS's hidden system serif (`/System/Library/Fonts/NewYork.ttf`, loaded via `ui.FACE_USER`) for large byte totals.
  * UI controls use clean sans-serif (`12–13 pt` Semibold/Medium, centered, cap-height trimmed).
  * Paths, commands, and tabular sizes in the companion web UI use monospace (`SFMono-Regular`, `Menlo`, `Consolas`).
  * Truncation strategy (`Cut.Middle` for filenames/paths keeping both ends, `Cut.Front` for status-bar full paths where the trailing segment matters most).
* **Layout discipline:** Quiet outer chrome, generous padding (`16–22 pt`), crisp `1 pt` hairline borders, unified `6–12 pt` corner radii, and zero decorative clutter. Note that Leech's web showcase explicitly honors `@media (prefers-reduced-motion: reduce)`.
* **What `bld` intentionally does *not* copy:** Leech's 3D cutaway projection, its SVG droplet brand mark, its pure-Metal custom text field/button drawing (replaced here by native AppKit controls for `NSSecureTextField`, VoiceOver, IME, and Finder DnD), and its exact `liquid.blood` shader source code.

### 1.2 Architectural Hints for Blood + macOS Metal Apps
From `package.blood`, `packaging/dock.m`, `main.blood`, `liquid.blood`, and `scripts/package-macos.sh`:
* **Pin the toolchain and UI revision:** `package.blood` pins `toolchain: "0.0.22"` and pins `anomalyco/blood`'s `pkg/ui` and `pkg/ui.tokens` by exact git commit SHA with `allow_ffi: true` and `allow_callbacks: [...]`.
* **ObjC/Metal glue via `ffi.macos`:** Native macOS sources compile cleanly inside `package.blood`:
  ```blood
  ffi: Ffi {
      symbols: ["your_shim_fn", ...]
      macos: Link {
          c_sources: ["shim/shim_platform.m"],
          c_flags: ["-std=c23", "-fobjc-arc"],
          frameworks: ["AppKit", "Metal", "QuartzCore"]
      }
  }
  ```
* **Material shader registration pattern:** When using `anomalyco/blood`'s `pkg/ui`, custom Metal fragment shaders can be registered via `blood_mac_register_material(host_handle, slot, msl_source, entry_name)`, returning `0` on compile failure so the app falls back to flat quads cleanly (`dress()`). If `bld` instead uses a thin AppKit/ObjC host with `CAMetalLayer` / `MTKView`, preserve the same **graceful flat-color fallback** when Metal compilation or device creation fails.
* **Thread & effect architecture:** `main.blood` spawns a dedicated worker task (`fork { work_off(jobs, results) }`) communicating over bounded/unbounded `std.sync.Channel`s so blocking tools (`/usr/bin/trash`, `open -R`, archiving) never stall the UI thread. Capabilities are declared explicitly (`needs { std.sys.Process, std.sys.Fs, std.os.Libc }`).
* **Ad-hoc macOS bundling (`scripts/package-macos.sh`):** Stage into a temp dir under `dist/`, verify `lipo "$exe" -verify_arch arm64`, generate `.icns` via `sips` + `iconutil`, validate `Info.plist` with `plutil -lint`, sign ad-hoc (`codesign --force --sign -`) and verify (`codesign --verify --strict`), then atomically swap into `dist/bld.app`.
  * **Measured Phase 0 baseline (`--release --opt z --lto full` + `strip` + `codesign --force --sign -`):** Pure Blood hello **84,672 B (82.7 KB)**, Blood + system `libarchive.2.dylib` **103,264 B (100.8 KB)**, Blood + ObjC/AppKit/Metal **101,856 B (99.5 KB)** (zero Homebrew runtime deps). On macOS arm64, `strip` invalidates the ad-hoc signature and causes `SIGKILL` (`137`) — always re-sign immediately after `strip`.
  * **`libcompression` system codecs:** `ZLIB`, `LZMA`, `LZFSE`, `LZ4` (`LZ4_RAW`), `BROTLI`, `LZBITMAP`, `LZRAVEN`, and `LZMESH`.
* **Standalone CLI dock icon:** `packaging/dock.m` checks `CFBundleIconFile` and sets `NSApp.applicationIconImage` only when launched as a bare binary outside a `.app` bundle.
* **Trash safety pattern:** Before calling `/usr/bin/trash`, Leech compares `lstat` device/inode/mtime (`same_folder`) to guard against symlink replacement races. `bld` should apply the same identity verification before trashing source items after compression.

---

## 2. Public Blood Ecosystem Research

All repositories below were verified directly via `https://madewithblood.com/` and the GitHub REST API (no unverified/guessed URLs):

| Repository | License | Relevance & Real Takeaways for `bld` |
| :--- | :--- | :--- |
| [cyriltovena/leech](https://github.com/cyriltovena/leech) | MIT | Reference red-and-black macOS Blood app. Shows `package.blood` ObjC/AppKit linking, `blood_mac_register_material` Metal slot fallback, `std.sync.Channel` worker isolation, `/usr/bin/trash` + `lstat` identity check, and `scripts/package-macos.sh` bundling. |
| [0xZKnw/blood-metal](https://github.com/0xZKnw/blood-metal) | MIT | Apple Metal **compute** bindings in Blood (`needs { metal.MetalSys } fails { metal.Error }`). Demonstrates idiomatic zero-unsafe wrapper design and immediate `defer dev.close()` resource cleanup. *(Compute only; rendering/presentation is outside its API.)* |
| [anomalyco/bpack](https://github.com/anomalyco/bpack) | MIT | Official Anomaly CLI tool in Blood building Linux OCI images/tar archives without Docker. Demonstrates isolating pure core logic into a self-contained `caps: []` library package (no FFI, no FS, no env) separate from the CLI shell — ideal blueprint for `bld`'s job planner / path sanitizer. |
| [starkwm/stark-blood](https://github.com/starkwm/stark-blood) | BSD-3-Clause | macOS system-service Blood libraries tested on **macOS 27** (pinned Blood `0.0.20`). Demonstrates swapping real macOS services with fake implementations for unit tests, `kqueue` file watching, `blood pkg add ... --allow-ffi --allow-callback ...`, and macOS global hotkeys. |
| [starkwm/skbd-blood](https://github.com/starkwm/skbd-blood) | BSD-3-Clause | Experimental macOS keyboard shortcut daemon port in Blood; useful reference for macOS key-event naming and modifier handling. |
| [fedeya/blood-pressure](https://github.com/fedeya/blood-pressure) | MIT | macOS Apple Silicon terminal monitor (pinned Blood `0.0.19`). Shows clean `package.blood` listing of macOS C/system FFI symbols (`sysctl`, `mach_host_self`, `kqueue`, `AudioQueue*`) and shipping standalone zero-runtime binaries. |
| [infinitytmbots/humanize.blood](https://github.com/infinitytmbots/humanize.blood) | MIT | Zero-dependency, zero-capability (`caps: []`) Blood library (Blood `0.0.21`) for formatting human-readable byte sizes/durations (`999_950` → `"1 MB"`) and parsing strings like `"1.5 GiB"` and `"1h30m"`. Directly applicable to `bld`'s `Split:` size parser and archive size display if compatible with the pinned toolchain. |
| [Versatly/madewithblood-cli](https://github.com/Versatly/madewithblood-cli) | MIT | Cross-platform native Blood CLI distribution reference: `SHA256SUMS` verification, `gh release verify-asset` attestation, and standalone single-binary installs to `~/.local/bin`. |
| [ryuzcorp/blade](https://github.com/ryuzcorp/blade) | Apache-2.0 | Community Blood runtime (Actor Durable Execution); confirms active third-party package patterns and Apache-2.0/MIT compatibility norms. |

**Cross-cutting Blood idioms observed:**
1. Separate **pure, zero-capability** domain logic (`caps: []`) from FFI/OS edges so `blood test` runs fast and deterministically without touching disk or spawning tools.
2. Always pin the exact Blood compiler version in `package.blood` / README (pre-alpha releases break between `0.0.19` → `0.0.22`).
3. Always provide explicit cleanup (`defer`) around native handles and fail-safe fallbacks around optional platform features.
4. Use `argv` arrays via `std.sys.Process` or `posix_spawn` — never shell strings.

---

## 3. Red-and-Black Design Tokens

All color values specify both **sRGB Hex / RGB** (for AppKit `NSColor(srgbRed:green:blue:alpha:)`) and **Linear sRGB Float3** (for Metal fragment shaders, since `MTLPixelFormatBGRA8Unorm_sRGB` expects linear output or manual gamma conversion). Contrast ratios are verified against WCAG 2.1.

### 3.1 Surfaces & Borders
| Token | sRGB Hex | RGB (0–255) | Linear Float3 (Metal) | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `bg.canvas` | `#0b0809` | `11, 8, 9` | `(0.0033, 0.0024, 0.0027)` | Root window canvas behind Metal backdrop |
| `bg.panel` | `#120d0f` | `18, 13, 15` | `(0.0060, 0.0040, 0.0048)` | Drawer/header/footer translucent surface (`α = 0.88–0.94`) |
| `bg.surface` | `#1a1416` | `26, 20, 22` | `(0.0103, 0.0070, 0.0080)` | Main compress card, input wells, table base |
| `bg.surface.alt` | `#141011` | `20, 16, 17` | `(0.0072, 0.0050, 0.0055)` | Alternating table rows (zebra striping) |
| `bg.lifted` | `#2a2123` | `42, 33, 35` | `(0.0232, 0.0152, 0.0168)` | Hover state, selected row subtle wash, secondary button hover |
| `bg.control` | `#241c1e` | `36, 28, 30` | `(0.0176, 0.0116, 0.0130)` | Inactive segmented buttons, dropdown face |
| `bg.active.tint` | `#513339` | `81, 51, 57` | `(0.0823, 0.0331, 0.0409)` | Active toggle/tab pill fill |
| `border.subtle` | `#382c2e` | `56, 44, 46` | `(0.0395, 0.0252, 0.0273)` | Card outline, table dividers, input resting border |
| `border.strong` | `#523e42` | `82, 62, 66` | `(0.0844, 0.0482, 0.0545)` | Hovered controls, popover edge |
| `border.focus` | `#ff6b78` | `255, 107, 120` | `(1.000, 0.147, 0.188)` | Keyboard focus ring (`2 pt`, `1 pt` offset) |

### 3.2 Brand & Blood-Red Accents
| Token | sRGB Hex | RGB (0–255) | Linear Float3 (Metal) | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `accent.primary` | `#d8152d` | `216, 21, 45` | `(0.6867, 0.0075, 0.0262)` | Primary CTA, checked checkboxes, slider fill (`#fff` text = **5.17:1 AA**) |
| `accent.primary.rich` | `#b81128` | `184, 17, 40` | `(0.4793, 0.0056, 0.0212)` | Solid button using `text.primary` bone ink (**5.63:1 AA**) |
| `accent.hover` | `#ec2a40` | `236, 42, 64` | `(0.8388, 0.0232, 0.0513)` | Primary CTA / checkbox hover |
| `accent.pressed` | `#a00d20` | `160, 13, 32` | `(0.3515, 0.0040, 0.0144)` | Active press state |
| `accent.deep` | `#4a0410` | `74, 4, 16` | `(0.0685, 0.0012, 0.0052)` | Liquid shadow base, armed-button ink on bone |
| `accent.liquid.fresh` | `#ef2430` | `239, 36, 48` | `(0.860, 0.018, 0.030)` | Progress liquid bright crest |
| `accent.liquid.rich` | `#ad0d1f` | `173, 13, 31` | `(0.420, 0.004, 0.014)` | Progress liquid mid-body |
| `accent.liquid.deep` | `#3f030d` | `63, 3, 13` | `(0.050, 0.0009, 0.0042)` | Progress liquid bottom/floor |
| `accent.meniscus` | `#ff806c` | `255, 128, 108` | `(1.000, 0.215, 0.150)` | Thin top-edge specular lip on active progress bar |
| `accent.halo` | `#aa1924` | `170, 25, 36` | `(0.400, 0.010, 0.018)` | Additive drag-over / active glow (low alpha `0.18–0.45`) |
| `accent.text` | `#ff7579` | `255, 117, 121` | `(1.000, 0.178, 0.191)` | Links, active shortcut badges, eyebrow labels (**6.99:1 AA** on `bg.surface`) |

### 3.3 Text & Semantic Status Tokens
| Token | sRGB Hex | RGB (0–255) | Contrast on `bg.surface` | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `text.primary` | `#f4eae4` | `244, 234, 228` | **15.35:1 (AAA)** | Primary labels, control text, archive names |
| `text.on.accent` | `#ffffff` | `255, 255, 255` | **5.17:1** on `#d8152d` | Primary crimson button label |
| `text.secondary` | `#b8a8a3` | `184, 168, 163` | **7.93:1 (AAA)** | Form subtitles, table headers, hint copy |
| `text.tertiary` | `#99888b` | `153, 136, 139` | **5.41:1 (AA)** | Menu shortcut hints (`⌃⇧Z`), placeholders, column metadata |
| `text.disabled` | `#8f7d80` | `143, 125, 128` | **4.68:1 (AA)** | Disabled controls (paired with `opacity: 0.55` on control chrome) |
| `state.success` | `#34c77b` | `52, 199, 123` | **8.31:1 (AAA)** | Verify passed, archive OK, completion flash |
| `state.warning` | `#f5a524` | `245, 165, 36` | **8.90:1 (AAA)** | Missing optional tool (`7zz`/`zstd`), byte-split interop notice, streaming-format notice |
| `state.error` | `#ff5c67` | `255, 92, 103` | **6.04:1 (AA)** | Password mismatch, checksum failure, Zip Slip blocked, backend crash |
| `state.armed.bg` | `#f4eae4` | `244, 234, 228` | **13.48:1 (AAA)** w/ `#4a0410` | Two-step destructive confirm (matches Leech's inverted armed state) |
| `state.encrypted` | `#ff988a` | `255, 152, 138` | **8.85:1 (AAA)** | Lock glyph badge & AES-256 indicator |

### 3.4 Typography Scale & Monospace Policy
* **UI Sans:** System San Francisco (`NSFont.systemFontOfSize(_:weight:)`):
  * Window / View Title: `13 pt` Semibold (`text.primary`)
  * Section / Method Label: `12.5 pt` Medium (`text.primary`)
  * Form Labels / Checkboxes: `12.5 pt` Regular/Medium (`text.primary`)
  * Table Headers / Captions / Helper Text: `11 pt` Semibold uppercase-tracked `+0.04em` or Regular (`text.secondary`)
  * Button Labels: `12.5 pt` Semibold
* **Display Serif (optional, hero numbers only):** `/System/Library/Fonts/NewYork.ttf` (with graceful fallback to SF Pro Rounded/Semibold if absent) — used solely for large summary byte totals (`28–36 pt`) in the completion card or empty-drop hero, echoing Leech.
* **Monospace (mandatory for technical data):** `NSFont.monospacedSystemFontOfSize(_:weight:)` (fallback `SFMono-Regular` / `Menlo`):
  * **Always use monospace with `tabular-nums`** for: file paths & archive internal paths, raw/packed byte sizes, compression ratios (`42.3%`), CRC-32/SHA-256 digests, timestamps in logs, `Split:` size values, `brew install ...` commands, sanitized CLI invocations, keyboard shortcut glyphs (when aligned in menus), and CLI progress tables.
  * **Numeric alignment:** Right-align Size, Packed, and Ratio columns in the archive browser table.
* **Radii & Spacing:**
  * Window corner radius: macOS native continuous superellipse (`~12–16 pt`, `NSFullSizeContentViewWindowMask`).
  * Inner card: `12 pt` radius, `1 pt` `border.subtle`, `14 pt` internal padding.
  * Inputs / dropdowns / buttons: `7–8 pt` radius.
  * Checkboxes: `5 pt` radius (`16×16 pt`).
  * Standard spacing grid: `4 / 8 / 12 / 16 / 20 pt`.

---

## 4. Hybrid AppKit + Metal Visual Architecture

### 4.1 Layer Stack (Bottom → Top)
```text
┌──────────────────────────────────────────────────────────┐
│ Layer 3: Native AppKit Controls (transparent backing)    │
│   NSPopUpButton · NSSlider · NSTextField ·               │
│   NSSecureTextField · NSButton (checkbox) · NSTableView  │
│   · VoiceOver · IME · Key Equivalents · NSDraggingDest   │
├──────────────────────────────────────────────────────────┤
│ Layer 2: Translucent Surface Cards (NSView / CALayer)    │
│   bg.surface (#1a1416 α=0.86), 1pt border.subtle         │
├──────────────────────────────────────────────────────────┤
│ Layer 1: Metal Backdrop & Progress Canvas (MTKView)      │
│   • Ambient obsidian-crimson radial drift (low Hz)       │
│   • Cursor-tracking magnetic red drag-over glow          │
│   • Liquid-metal horizontal progress bar slot            │
│   • One-shot completion/error pulse                      │
├──────────────────────────────────────────────────────────┤
│ Layer 0: NSWindow (bg.canvas #0b0809, dark appearance)   │
└──────────────────────────────────────────────────────────┘
```
* Force `window.appearance = NSAppearance(named: .darkAqua)` so native scrollbars, pop-up menus, sliders, and focus rings render cleanly against `#0b0809`.
* Keep `MTKView.isPaused = true` whenever the window is idle with no drag, no active job, and no decaying pulse — or cap to `30 fps` max while idle-breathing is enabled (`preferredFramesPerSecond = 30`, dropping to `60 fps` only during active drag/compression). Respect `Reduce Motion` by pausing completely and rendering static frames on state change.
* Register the entire window content view as an `NSDraggingDestination` so dropping anywhere inside the window highlights the Metal drop rim seamlessly.

### 4.2 View A: Compact Keka-Style Compress Window (Default)
* **Default Geometry:** `360 × 456 pt` (fixed width `340–420 pt`, compact non-bloated panel; mirrors `ss/keka.png` footprint while leaving breathing room for the renamed Trash label without clipping).
* **Chrome:** Unified hidden titlebar (`titlebarAppearsTransparent = true`), standard traffic lights top-left, subtle `bld` wordmark + small mode toggle pill (`Compress | Browse`) + Diagnostics Log icon button (`⌘L`) top-right.

```text
┌──────────────────────────────────────────────────────────┐
│ ● ● ●          bld           [Browse ↗] [⌘L]             │
├──────────────────────────────────────────────────────────┤
│  Format:  [  ZIP                           ⌃⇧Z  ▾ ]     │
│                                                          │
│  ┌────────────────────────────────────────────────────┐  │
│  │  Method: Normal                                    │  │
│  │  ●━━━━━●━━━━━━●━━━━━━●━━━━━━●━━━━━━●               │  │
│  │  Store  Fast        Normal       Ultra             │  │
│  │                                                    │  │
│  │      Split:  [ Example: 5 MB                     ] │  │
│  │   Password:  [ •••••••••••••••••••••••           ] │  │
│  │     Repeat:  [ •••••••••••••••••••••••           ] │  │
│  │              [ ] Use AES-256 encryption            │  │
│  │              (WinZip AE-2 · not readable by unzip) │  │
│  └────────────────────────────────────────────────────┘  │
│                                                          │
│  [✓] Exclude Mac resource forks                          │
│  [✓] Verify compression integrity                        │
│  [ ] Move file(s) to Trash after compression             │
│  [ ] Archive items separately                            │
│                                                          │
│  ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐  │
│  │     Drop files or folders to compress (.zip)      │  │
│  │     or drop an archive to browse · [Choose…]      │  │
│  └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘  │
│  [░░░░░░░░░░░░░░ Metal liquid progress bar ░░░░░░░░░░]   │
│  Ready · 1.24 GB free on Macintosh HD              [Log] │
└──────────────────────────────────────────────────────────┘
```

#### Exact Controls & Keyboard Shortcuts (Mirroring `ss/keka.png`)
All 16 formats from `ss/keka.png` retain their exact `⌃⇧` shortcuts for muscle-memory parity. Formats are grouped visually in the `NSPopUpButton` menu with separators:

| Group | Format | Shortcut | v1 Status | Availability Badge in Menu |
| :--- | :--- | :--- | :--- | :--- |
| **Core (System)** | `ZIP` *(default)* | `⌃⇧Z` | **Core** | Always enabled (`libarchive 3.7.4` incl. WinZip AE-2 AES-256) |
| | `TAR` | `⌃⇧T` | **Core** | Always enabled |
| | `GZIP` (`.tar.gz` / `.gz`) | `⌃⇧G` | **Core** | Always enabled |
| | `BZIP2` (`.tar.bz2` / `.bz2`) | `⌃⇧B` | **Core** | Always enabled |
| | `XZ` (`.tar.xz` / `.xz`) | `⌃⇧X` | **Core** | Always enabled |
| | `AAR` (`.aar` / `.aea`) | `⌃⇧A` | **Core** | Always enabled (`/usr/bin/aa` + `/usr/bin/aea`, min 17-char pw for AEA) |
| | `DMG` | `⌃⇧D` | **Core** | Always enabled (`/usr/sbin/diskutil image create`; `hdiutil` deprecated) |
| | `BROTLI` | `⌃⇧R` | **Core (raw) / Opt.** | Native via `libcompression` (`COMPRESSION_BROTLI`) or Homebrew `brotli` |
| **Optional (Detected)** | `7Z` | `⌃⇧7` | **Optional** | Unencrypted OK via `libarchive`; **encrypted requires `7zz`** (fail closed) |
| | `ZSTD` (`.tar.zst` / `.zst`) | `⌃⇧S` | **Optional** | Requires detected `zstd` binary (system `libarchive` shells out, `rc=-20`) |
| **Deferred (Hidden by default)** | `LZIP` | `⌃⇧L` | Deferred | Built into system `libarchive 3.7.4`, hidden in v1 for focus |
| | `LZ4` | `⌃⇧4` | Deferred | Raw via `libcompression` / detected `lz4` CLI; hidden in v1 |
| | `LRZIP` | `⌃⇧P` | Deferred | Hidden (not in v1) |
| | `SNAPPY` | `⌃⇧N` | Deferred | Hidden (not in v1) |
| | `WIM` | `⌃⇧W` | Deferred | Hidden (not in v1) |
| | `ISO` | `⌃⇧I` | Deferred | `libarchive` R/W works (>64 KB buf), hidden in v1 |

*(Per `concepts_brief.md`, **hide deferred formats** rather than exposing dead menu items; keep their `⌃⇧` shortcut bindings reserved so future releases never collide.)*

#### Compression Slider (6 Discrete Stops)
Mirrors `ss/keka.png`'s `Method: <label>` header and tick spacing (labels beneath stops `0`, `1`, `3`, `5`; minor ticks at `2`, `4`):
* `0` — `Store` (`No compression`, copy only)
* `1` — `Fastest` (minimal CPU, labeled `Fastest` in header, tick dot)
* `2` — `Fast` (labeled under tick)
* `3` — `Normal` (default, balanced)
* `4` — `Maximum` (minor tick dot, high ratio)
* `5` — `Ultra` (max dictionary/effort, labeled under tick)

#### Label & Safety Details
* **Renamed checkbox:** `Move file(s) to Trash after compression` (replacing `ss/keka.png`'s ambiguous `Delete file(s) after compression`). Tooltip: *"Reversible — moves originals to macOS Trash only after compression finishes, all split volumes flush, and integrity verification passes."*
* **Password / Repeat mismatch:** Inline border turns `state.error` (`#ff5c67`) with a `11 pt` message directly beneath `Repeat:`: `"Passwords do not match"`. Compression trigger stays disabled until matched or cleared. Never log or expose password contents in diagnostics or `argv`.
* **AES-256 checkbox:** Disabled/dimmed when `Password` is empty (matching `ss/keka.png`) OR when the selected format lacks genuine AES-256 support. Never silently falls back to ZipCrypto (`traditional`). On `ZIP`, uses system `libarchive 3.7.4` WinZip AE-2 AES-256 natively (no `7zz` needed; shows subtle interop note that stock macOS `unzip 6.00` cannot decrypt AE-2). On `AAR/AEA`, validates password length **≥17 chars** (per `/usr/bin/aea` profile 5 `scrypt` requirement).
* **Window Keyboard Shortcuts:**
  * `⌃⇧<key>` — Switch target format (table above)
  * `⌘O` — Open archive to browse (or choose files to compress)
  * `⌘E` — Extract All (in Browse mode)
  * `⇧⌘E` — Extract Selected (in Browse mode)
  * `⌘T` — Test archive integrity (in Browse mode)
  * `⌘F` — Focus search bar (in Browse mode)
  * `⌘L` — Toggle copyable Diagnostics Log drawer
  * `⌘.` / `Esc` — Cancel active compression/extraction (with confirmation if partial archive cleanup needed)
  * `⌘B` — Toggle between Compress view and Browse view
  * `⌥` while dropping — Override default action (e.g., show format/destination save dialog)

### 4.3 View B: WinRAR-Style Archive Browser Drawer (Context Switch)
Automatically opens when an archive file is dropped onto the window/Dock or opened from Finder via `CFBundleDocumentTypes`. Animates window expansion smoothly (`220 ms` spring/ease-out, instant under Reduce Motion) to default **`760 × 520 pt`** (resizable, minimum **`620 × 420 pt`**).

```text
┌────────────────────────────────────────────────────────────────────────┐
│ ● ● ●   bld   [Extract All] [Extract Sel.] [Test] [+ Add]   [◧] [⌘L]  │
├────────────────────────────────────────────────────────────────────────┤
│ Archive › project.zip › src › core              [ Search entries  ⌘F ] │
├────────────────────────────────────────────────────────────────────────┤
│ ⚠ Streaming archive (.tar.xz): browsing scans once; single-file       │
│   extract decompresses sequentially.                                   │
├────────────────────────────────────────────────────────────────────────┤
│ Name                      │      Size │    Packed │ Ratio │ 🔒 │ Mod.  │
│ ─────────────────────────┼───────────┼───────────┼───────┼────┼────── │
│ ▸ 📁 assets/              │   42.8 MB │   38.1 MB │ 11.0% │    │ Nov 2 │
│   📄 archive.blood        │   18.4 KB │    5.2 KB │ 71.7% │ 🔒 │ Today │
│   📄 secrets.env          │    1.1 KB │    0.9 KB │ 18.2% │ 🔒 │ Today │
│   📄 README.md            │    6.3 KB │    2.4 KB │ 61.9% │    │ Dec 1 │
├────────────────────────────────────────────────────────────────────────┤
│ 4 items (128 total) · 42.8 MB → 38.1 MB (11.0% saved) · AES-256 · ZIP │
│ [░░░░░░░░░░░░░░░░ Metal liquid progress bar (active ops) ░░░░░░░░░░░░] │
└────────────────────────────────────────────────────────────────────────┘
```

#### Browser Specifications
* **Table Implementation:** Native `NSTableView` inside `NSScrollView` (view-based, row height `24 pt`, alternating `bg.surface` / `bg.surface.alt`, sortable column headers, multiple selection, keyboard arrow/return/space navigation). Naturally virtualizes **100k+ entries** with bounded memory via streaming pagination/index array.
* **Columns (Monospace right-aligned for numerics):**
  1. `Name` (flex, min `220 pt`): SF Symbol file/folder icon + name (`Cut.Middle` truncation; `⌘C` copies internal path).
  2. `Size` (`86 pt`, right, mono): Uncompressed logical bytes (`humanize`-style units).
  3. `Packed` (`86 pt`, right, mono): Compressed size in archive (`—` for streaming formats when unknown per entry).
  4. `Ratio` (`64 pt`, right, mono): Space saved `%` (e.g. `71.7%`, or `0.0%` for stored). Colored `state.success` when `≥50%`, `text.secondary` otherwise, `state.warning` if negative expansion.
  5. `Enc.` (`32 pt`, center): `lock.fill` SF Symbol tinted `state.encrypted` (`#ff988a`) when encrypted; tooltip shows scheme (`AES-256` vs legacy `ZipCrypto` warning).
  6. `Modified` (`104 pt`, right, mono): Compact date (`Today 14:22`, `2026-11-02`).
  7. *(Optional hidden-by-default columns via header right-click):* `Method`, `CRC-32`, `Permissions`.
* **Toolbar Actions:**
  * `Extract All` (primary crimson button `#d8152d`, `⌘E`) — extracts next to archive or chosen folder; creates top-level wrapper folder automatically if archive has >1 root item (anti-tarbomb).
  * `Extract Sel.` (`⇧⌘E`) — enabled when ≥1 row selected; runs selective extraction respecting Zip Slip sanitizer.
  * `Test` (`⌘T`) — verifies CRC/integrity without writing extracted files; shows inline pass/fail banner.
  * `+ Add` — enabled **only** for writable random-access formats supporting update (`ZIP`, `7Z` via `7zz`); disabled with tooltip on read-only/streaming formats (`RAR`, `TAR.*`, `DMG`, `AAR`).
  * `Compress View` (`◧`, `⌘B`) — collapses smoothly back to the `360×456` Keka-style panel.
  * `Log` (`⌘L`) — toggles bottom Diagnostics Log drawer.
* **Breadcrumb & Search Bar:**
  * Interactive path segments (`Archive › dir › subdir`) with `…` collapsing on narrow windows. Double-clicking a folder navigates in; `←` / `⌫` / `Esc` returns up.
  * Search (`⌘F`) filters the indexed tree in real time with match count in the footer.
* **Password Prompt Sheet:** When opening an encrypted-header archive (`7Z -mhe`, `RAR -hp`) or extracting encrypted entries, present a compact modal sheet with `NSSecureTextField`, optional `"Show password"` eye toggle, inline wrong-password shake + error message, and zero password persistence after job end.
* **Special States:**
  * *Streaming banner:* Amber-tinted (`state.warning` @ 10% fill) dismissible strip on `TAR.GZ`/`TAR.XZ`/`TAR.BZ2`/`TAR.ZST`.
  * *Malicious path warning:* If any entry contains `..`, absolute root `/`, or escaping symlink, flag row with `exclamationmark.triangle.fill` (`state.error`) and refuse extraction of that entry with clear log details.
  * *Empty archive:* Centered muted label `"Archive is empty"` + `Add files…` CTA if writable.
  * *Corrupted archive:* Red top banner with `"Archive header or checksum is invalid"` + `Open Log` + `Try Rescue Extract` (optional/read-only).

### 4.4 Diagnostics Log Drawer (Copyable)
Toggled via `⌘L` or the footer `[Log]` pill (slides out `180 pt` height below main window, resizable):
* Header bar: `Diagnostics` · filter segmented pill (`All | Warnings | Errors`) · `Copy Log` (copies plain text w/ feedback tick) · `Save…` · `Clear`.
* Content: Monospace `11 pt` selectable `NSTextView` on `#0e0a0b` (`bg.canvas` slightly lifted) with color-coded tags (`[INFO]` `#b8a8a3`, `[CMD]` `#ff7579`, `[WARN]` `#f5a524`, `[ERR]` `#ff5c67`, `[OK]` `#34c77b`).
* **Logged fields per job:** ISO-8601 timestamp, job ID, format + backend chosen (`libarchive`, `/usr/bin/aea`, `7zz`), **sanitized** `argv` array (password values **always** replaced with `[REDACTED]`), exit code / errno, bytes in → bytes out + ratio, elapsed ms, skipped files / excluded macOS metadata count, and Trash action outcome.

---

## 5. Fluid Metal Backdrop & Progress Shader Spec

Rendered by a single lightweight fragment shader pipeline (`MTKView` / `CAMetalLayer`, target shader budget `< 15 KB` MSL, zero bundled textures or noise LUTs — pure procedural math, echoing Leech's `liquid.blood`).

### 5.1 Uniform Interface (Contract for Builders)
```c
typedef struct {
    float2 viewport_px;
    float2 pointer_uv;      // Normalized cursor (0..1) during drag-over
    float  time;            // Wrapped 0..8.0s clock (seamless periodic waves)
    float  progress;        // 0.0..1.0 (negative = indeterminate stream)
    float  velocity;        // 0.0..1.0 smoothed byte-throughput stir
    float  drag_amount;     // 0.0..1.0 eased magnetic drag-over intensity
    float  pulse_done;      // 1.0 → 0.0 one-shot success decay (~0.9s)
    float  pulse_error;     // 1.0 → 0.0 one-shot error decay (~1.1s)
    float  reduce_motion;   // 1.0 = Accessibility Reduce Motion active
    uint   mode;            // 0 = idle, 1 = active_bar, 2 = complete, 3 = error
} BldShaderUniforms;
```
**Color-space rule:** All fragment math runs in **linear sRGB** (using the `Linear Float3` values in Section 3) with gentle triangular/IGN dithering (`±0.5/255`) to eliminate dark-gradient banding on `#0b0809` OLED/XDR panels.

### 5.2 Visual States
1. **Idle Ambient Blood-Pulse / Obsidian Mesh (`drag_amount = 0`, no active job):**
   * Base `#0b0809` obsidian field with two very soft, slow-drifting elliptical blood-tinted gradient lobes (`#4a0410` at `α = 0.22` top-right, `#1f070c` at `α = 0.18` bottom-left).
   * Breathing period `~8.0 s` (`0.125 Hz`), subtle ±3% luminance oscillation — atmospheric, never distracting behind form controls.
   * Idle FPS capped at `30 fps` (or fully paused when window is unfocused/occluded).
2. **Drag-Over Magnetic Red Glow (`drag_amount: 0 → 1`, `160 ms` ease-out):**
   * Cursor-tracking radial crimson bloom (`accent.halo` `#aa1924` linear `(0.40, 0.010, 0.018)`) centered at `pointer_uv`, falloff `exp(-d / 0.18)`.
   * Rounded-rect inner rim glow along the window perimeter (`2 pt` crisp `#ff6b78` core + `18 pt` soft red bleed).
   * Subtle animated darkening scrim (`#0b0809` @ `α = 0.35`) over background cards so the centered drop label (*"Drop to compress as `.zip`"* or *"Drop to browse `archive.zip`"*) pops cleanly.
3. **Active Compression / Extraction Liquid Bar (`mode = 1`):**
   * Dedicated `8–10 pt` tall rounded track (expands to `22 pt` if displaying inline `"42% · 182 MB/s · 0:08 left"` text band) spanning the window footer.
   * Horizontal liquid fill (`accent.liquid.deep` → `rich` → `fresh`) driven by `progress`:
     * Leading right edge has a slightly curved meniscus lip glowing with `accent.meniscus` (`#ff806c`), modulated by `velocity` (higher throughput → livelier wave amplitude; stalled I/O → settles calm).
     * When displaying overlaid text, dim the center vertical band slightly (`1.0 - 0.38 * band`) so white monospace percentage text stays ≥4.5:1 legible.
     * **Indeterminate mode (`progress < 0`):** Used for streaming reads or unknown-size external tools — a smooth crimson energy wave sweeps left-to-right every `1.8 s`.
4. **Completion Pulse (`pulse_done: 1 → 0`, `~0.9 s`):**
   * Single horizontal sheen flash from left→right across the full progress bar transitioning from `#ef2430` to `#34c77b` (`state.success`), accompanied by a faint one-shot outer border shimmer (`0.12` alpha) that decays cleanly to zero. **No looping glow.**
5. **Error Pulse (`pulse_error: 1 → 0`, `~1.1 s`):**
   * Two damped low-frequency edge-vignette pulses in `state.error` (`#ff5c67`, linear peak `0.30` α at window edge only, never flashing the whole window — avoids seizure/discomfort). Progress bar freezes at last offset and tints deep scarlet with diagonal hatch/static stop state.
6. **Reduced Motion (`accessibilityDisplayShouldReduceMotion == true`):**
   * Zero time-based wave animation, zero drifting mesh, zero shimmer/vignette pulses.
   * Idle renders a single static `#0b0809` + subtle `#26070d` corner vignette.
   * Drag-over shows an instant static `2 pt` `#d8152d` border + darkened scrim.
   * Active progress renders a crisp solid `#d8152d` rounded bar (indeterminate uses a static `#ad0d1f` pill with `"Working…"` text).
   * Completion/error switches bar tint statically to `#34c77b` / `#ff5c67`.
7. **Shader Compile Failure Fallback:** If `MTKCreateSystemDefaultDevice()` returns `nil` or MSL compilation fails, hide `MTKView` and paint flat AppKit `bg.canvas` / `accent.primary` progress bar layers. Log the warning to Diagnostics (`[WARN] Metal unavailable; using flat fallback`).

---

## 6. Per-Format UI Control State Matrix

Single source of truth matching `BackendSpec` in the Blood core engine. **Never ignore a checked checkbox or silently downgrade security.** Hovering any disabled control displays its exact tooltip reason.

Legend: `ON` = enabled (default checked) · `off` = enabled (default unchecked) · `opt` = enabled when applicable · `DIS` = disabled/dimmed · `COND` = conditional (see notes)

| Format (Status) | Compression Slider | `Split` Size | `Password` / `Repeat` | `Use AES-256` | `Exclude Mac resource forks` | `Verify integrity` | `Move to Trash` | `Archive separately` | Missing-Tool Hint |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`ZIP`** *(Core)* | `opt` (`Store..Ultra` → `0..9`) | `COND` (`.z01/.zip` via `7zz` / `/usr/bin/zip -s` unencrypted **or** labelled raw `.001` byte-split) | `opt` (native WinZip AE-2 AES-256 via `libarchive 3.7.4`; **no `7zz` needed**) | `ON` *(when password entered — native AE-2 AES-256 `0x9901`; **never** `"traditional"` ZipCrypto)* | `ON` (`COPYFILE_DISABLE` / skip `._*`, `.DS_Store`, `__MACOSX`) | `ON` (re-read + CRC/test) | `off` (post-verify only) | `off` | Subtle info tooltip: *"Stock `unzip 6.00` cannot decrypt AE-2; use bld, Keka, 7-Zip, or WinRAR."* |
| **`TAR`** *(Core)* | `DIS` (*"TAR does not compress — pick GZIP/XZ/ZSTD"*) | `opt` (**raw byte-split** `.tar.001` w/ amber interop tooltip) | `DIS` (*"TAR has no native encryption — use ZIP AE-2, AEA, or 7Z"*) | `DIS` (*"Not supported by TAR"*) | `ON` (`--no-mac-metadata`) | `ON` (read-back header/EOF check) | `off` | `off` | None |
| **`GZIP`** *(Core)* | `opt` (`Store`→`0` warn/tar, `1..9`) | `opt` (**raw byte-split** `.001`, amber tooltip) | `DIS` (*"GZIP has no native encryption"*) | `DIS` | `ON` *(when wrapped as `.tar.gz`; single-file raw `.gz` ignores w/ tooltip)* | `ON` (`gzip -t` / stream read-back) | `off` | `off` *(multiple inputs auto-wrap as `.tar.gz` unless checked)* | None |
| **`BZIP2`** *(Core)* | `opt` (`1..9`; `Store` maps to `1` w/ tooltip) | `opt` (**raw byte-split** `.001`, amber tooltip) | `DIS` (*"BZIP2 has no native encryption"*) | `DIS` | `ON` *(for `.tar.bz2`)* | `ON` (stream read-back) | `off` | `off` | None |
| **`XZ`** *(Core)* | `opt` (`0..9`; `Ultra`→`9e` extreme) | `opt` (**raw byte-split** `.001`, amber tooltip) | `DIS` (*"XZ has no native encryption"*) | `DIS` | `ON` *(for `.tar.xz`)* | `ON` (stream read-back) | `off` | `off` | None |
| **`AAR` / `AEA`** *(Core)* | `opt` (`lzfse`, `lz4`, `zlib`, `lzma`, `lzraven` mapped across stops) | `DIS` (*"Split not supported for Apple Archive"*) | `opt` (wraps as `.aea` via `/usr/bin/aea`; **min 17 chars** for profile 5 `scrypt`!) | `ON` *(locked ON when password entered — native AES-256-GCM authenticated via `/usr/bin/aea`)* | `ON` (`-exclude-field xat,acl -exclude-name .DS_Store`) | `ON` (`/usr/bin/aa verify` / extract-test) | `off` | `off` | Inline validation if password length ≤ 16 chars (*"AEA requires ≥17 chars"*) |
| **`DMG`** *(Core)* | `opt` (`UDRO` Store, `UDZO`, `ULFO`, `ULMO` Ultra/lzma via **`/usr/sbin/diskutil image create`**) | `DIS` *(use `hdiutil` legacy only if native `.dmgpart` added later)* | `opt` (`diskutil image create --encrypt --stdinpassphrase`) | `ON` *(locked ON when password entered — AES-256 native)* | `DIS` (*"DMG preserves HFS+/APFS filesystem metadata"*) | `ON` (`hdiutil verify` / `diskutil image` check) | `off` | `off` | None (macOS system tool; avoids `hdiutil create` deprecation warnings) |
| **`7Z`** *(Optional: `7zz` for enc.)* | `opt` (`-mx=0,1,3,5,7,9` / `libarchive` lzma2) | `COND` (**native** `-v<size>` `.7z.001/.002` when `7zz` present) | `COND` (**Requires `7zz`!** `libarchive` silently ignores passphrase for `.7z`!) | `COND` (**Requires `7zz`.** Disabled w/ popover if `7zz` absent; fail closed) | `ON` (exclude `._*`, `.DS_Store`) | `ON` (`7zz t` or read-back) | `off` | `off` | `brew install sevenzip` (required for encrypted `.7z`) |
| **`ZSTD`** *(Optional: `zstd`)* | `opt` (`1, 3, 6, 12, 19, 22` / `--ultra`) | `opt` (**raw byte-split** `.001`, amber tooltip) | `DIS` (*"ZSTD has no native encryption"*) | `DIS` | `ON` *(for `.tar.zst`)* | `ON` (`zstd -t` / read-back) | `off` | `off` | `brew install zstd` (explicitly probe `/opt/homebrew/bin` for Finder-launched GUI) |
| **`BROTLI`** *(Core raw / Opt.)* | `opt` (`0, 1, 4, 6, 9, 11`) | `opt` (**raw byte-split** `.001`, amber tooltip) | `DIS` (*"BROTLI has no native encryption"*) | `DIS` | `ON` *(for `.tar.br`)* | `ON` (`brotli -t` / stream read-back) | `off` | `off` | Native via `libcompression` (`COMPRESSION_BROTLI`); `brew install brotli` optional |
| **`RAR`** *(Extract-only)* | `DIS` (no creation) | `DIS` | `opt` *(extract prompt only)* | `DIS` | `DIS` | `opt` *(Browse/Test only)* | `DIS` | `DIS` | `brew install sevenzip` / `rar` (`libarchive` has `rar`/`rar5` read init; fixture-verify) |
| **`LZIP`, `LZ4`, `LRZIP`, `SNAPPY`, `WIM`, `ISO`** *(Deferred)* | Hidden from default menu in v1 | — | — | — | — | — | — | — | Note: `lzip` & `iso9660` (>64 KB buf) built into system `libarchive`; `lz4` in `libcompression` |

### 6.1 Key UX Safeguards on Matrix Controls
1. **Explicit Split-Mode Labelling:** When `Split:` is non-empty on a format that only supports **raw byte splitting** (`TAR`, `GZIP`, `BZIP2`, `XZ`, `ZSTD`, `BROTLI`), display a compact amber caption below the field:
   * `"Creates raw byte parts (.001, .002) — concatenate before extracting in other tools."`
   * On native split formats (`7Z`), show: `"Creates native multi-volume archive (.7z.001, .7z.002)."`
   * Minimum valid split size: `64 KB`; show inline error if parser fails (accepts `5 MB`, `5MB`, `1.5 GiB`, `512K`).
2. **AES-256 & Encryption Fail-Closed Rules (Synced w/ Phase 0):**
   * **`ZIP` AES-256 works out of the box:** macOS 27.3 `/usr/lib/libarchive.2.dylib` (3.7.4) natively writes & reads WinZip AE-2 AES-256 (`0x9901`, strength `3`). **Never** silently substitute `"traditional"` (PKZip 2.0) when AES-256 is requested. Display a compact non-blocking info note that stock `/usr/bin/unzip 6.00` prints `Unk:099` and cannot decrypt AE-2.
   * **Encrypted `.7z` strictly requires `7zz`:** System `libarchive 3.7.4` **silently ignores** `archive_write_set_passphrase` on `7zip` (`enc=0`). Block encrypted `.7z` creation unless `7zz` is present and show the Missing-Tool Popover offering:
     * **Primary CTA:** `Install sevenzip` (copies `brew install sevenzip`)
     * **Alternative CTA:** `Switch to ZIP (AES-256)` or `.aea` (Apple-native authenticated encryption)
   * **`AEA` password minimum:** `/usr/bin/aea` profile 5 (`scrypt`) rejects passwords **≤16 characters**. Validate inline before launch (red border + `"AEA requires at least 17 characters"`) and always pass via mode-`0600` temp file (`-password <file>`), never `-password-value` on `argv`.
3. **Trash Safety Invariant:** `Move file(s) to Trash after compression` runs **only** when:
   * Archive creation exited `0`,
   * All split parts are closed and flushed to disk,
   * Integrity verification passed (if checked),
   * Source path still matches pre-compression `lstat` device/inode/mtime (prevents TOCTOU symlink races).
   * If any item in a batch fails, originals for failed items remain untouched and a clear summary lists which were moved vs. kept.

### 6.2 Missing-Tool Install Hint Popover
Triggered by clicking a dimmed optional format (`7Z`, `ZSTD`, `BROTLI`, or `RAR` extract) or the inline `[Fix…]` badge next to `Use AES-256 encryption`.

```text
┌─────────────────────────────────────────────┐
│  ⚠  7Z requires `7zz` (not installed)       │
│                                             │
│  `bld` stays tiny by using optional tools   │
│  from Homebrew instead of bundling codecs.  │
│                                             │
│  ┌───────────────────────────────────────┐  │
│  │ $ brew install sevenzip        [Copy] │  │
│  └───────────────────────────────────────┘  │
│                                             │
│  Or use a built-in format: [.aea] [.zip]    │
│                                             │
│  [Re-check Tools]                 [Close]   │
└─────────────────────────────────────────────┘
```
* Clicking `[Copy]` puts the exact command on `NSPasteboard` and briefly flips label to `Copied ✓` (`state.success`).
* Clicking `[Re-check Tools]` re-runs the runtime capability probe (`PATH` + `/opt/homebrew/bin` + `/usr/local/bin`) immediately without restarting `bld.app`.
* Popover styling: `bg.surface` (`#1a1416`), `border.strong` (`#523e42`), `10 pt` radius, `state.warning` icon, monospace command box on `#0e0a0b`.

---

## 7. macOS `Info.plist` Finder Integration Spec

### 7.1 Bundle Metadata Keys
| Key | Value | Notes |
| :--- | :--- | :--- |
| `CFBundleIdentifier` | `dev.bld.archiver` *(replace w/ owner reverse-DNS before release)* | Unique app ID |
| `CFBundleName` / `CFBundleDisplayName` | `bld` | Matches CLI |
| `CFBundleExecutable` | `bld-gui` *(or `bld`)* | Universal or `arm64` verified via `lipo` |
| `CFBundlePackageType` | `APPL` | Standard macOS bundle |
| `CFBundleIconFile` | `bld.icns` | Built via `sips` + `iconutil` (16–512 @1x/@2x) |
| `LSMinimumSystemVersion` | `15.0` | Matches Blood macOS floor |
| `LSApplicationCategoryType` | `public.app-category.utilities` | Finder category |
| `NSHighResolutionCapable` | `true` | Retina Metal crispness |
| `NSPrincipalClass` | `NSApplication` | AppKit host |

### 7.2 `CFBundleDocumentTypes` & UTIs
Register `LSHandlerRank: Alternate` (never hijack Archive Utility as `Owner` unless user chooses `"Always Open With"` in Finder):

| Format | Extensions | UTI (`LSItemContentTypes`) | Role | Imported/Exported? |
| :--- | :--- | :--- | :--- | :--- |
| ZIP | `.zip`, `.zipx` | `public.zip-archive`, `com.pkware.zip-archive` | `Editor` | System-declared |
| TAR | `.tar` | `public.tar-archive` | `Editor` | System-declared |
| GZIP / TAR.GZ | `.gz`, `.tgz`, `.tar.gz` | `org.gnu.gnu-zip-archive`, `org.gnu.gnu-zip-tar-archive` | `Editor` | System-declared |
| BZIP2 / TAR.BZ2 | `.bz2`, `.tbz`, `.tbz2` | `public.bzip2-archive`, `org.bzip.bzip2-tar-archive` | `Editor` | System-declared |
| XZ / TAR.XZ | `.xz`, `.txz` | `org.tukaani.xz-archive`, `org.tukaani.tar-xz-archive` | `Editor` | `UTImportedTypeDeclarations` |
| Apple Archive | `.aar` | `com.apple.archive` | `Editor` | System-declared |
| Apple Encrypted Archive | `.aea` | `com.apple.encrypted-archive` | `Editor` | `UTImportedTypeDeclarations` (if absent on target SDK) |
| Disk Image | `.dmg` | `com.apple.disk-image-udif` | `Viewer` | System-declared |
| 7-Zip | `.7z` | `org.7-zip.7-zip-archive` | `Editor` | `UTImportedTypeDeclarations` |
| Zstandard | `.zst`, `.tzst` | `com.github.facebook.zstd-archive` | `Editor` | `UTImportedTypeDeclarations` |
| Brotli | `.br`, `.tbr` | `org.brotli.brotli-archive` | `Viewer` | `UTImportedTypeDeclarations` |
| RAR | `.rar` | `com.rarlab.rar-archive` | `Viewer` | `UTImportedTypeDeclarations` |
| Split Volume Part 1 | `.001` | `public.data` *(do **not** bind globally to avoid hijacking unrelated `.001` files; detect in-app when dropped)* | — | — |
| Generic Files (Dock Drop) | Any file / folder | `public.item`, `public.folder` *(via `application:openURLs:` fallback / Finder Open With)* | `Viewer` (`Rank: None`) | Allows dropping arbitrary files/folders onto the Dock icon to compress |

*(Use `UTImportedTypeDeclarations` with `UTTypeConformsTo: ["public.archive", "public.data"]` for formats not built into macOS UTI registries, plus `LSHandlerRank: Alternate`.)*

### 7.3 Dock & Window Drag-and-Drop Behavior
| User Action | Routing Rule |
| :--- | :--- |
| Drop **1 supported archive** (window or Dock) | Open **View B (Browse drawer)** immediately; populate table asynchronously. *(Hold `⌥` to compress it instead, e.g. double-wrap/re-encrypt.)* |
| Drop **1 non-archive file or folder** | Open **View A (Compress)** with item **staged** for one-click confirm (matches §9 baseline; optional preference enables immediate auto-compress with last-used safe defaults). |
| Drop **multiple items** (all non-archive) | Stay in **View A**. If `Archive items separately` is checked → enqueue N parallel/serial jobs. Otherwise → create single archive named after common parent folder (or first item + count) with all items as roots. |
| Drop **multiple items** (all archives) | Prompt compact pill choice: `[Extract All (N)]` · `[Open First in Browser]` · `[Compress Together]`. |
| Drop **mixed** (archives + regular files) | Compress together in **View A** (never accidentally extract into user's folder). |
| Drop **files onto open Browse drawer** (writable format) | Highlight table border in red halo (`+ Add N items to archive.zip`); confirm and append. On non-writable format, reject drag cursor with `NSDragOperationNone` and subtle tooltip. |
| Drop **missing-tool archive** (e.g., `.7z` without `7zz`) | Switch to Browse header showing amber Missing-Tool banner with `brew install sevenzip` `[Copy]` + `[Re-check Tools]`. |

---

## 8. CLI UX Specification (`bld`)

The standalone CLI shares the exact Blood core engine and capability registry as `bld.app`.

### 8.1 `--help` Output Contract
```text
bld — fast, minimal macOS archiving & compression

USAGE:
  bld <command> [options] <inputs...>
  bld --help | --version

COMMANDS:
  compress, c   Create an archive from files or folders
  extract,  x   Extract an archive (auto-detects format; blocks Zip Slip)
  list,     l   List archive contents (supports --json for scripting)
  test,     t   Verify archive integrity without extracting files
  info          Print archive metadata, format, backend, and encryption
  formats       Show supported formats and detected backend capabilities
  doctor        Probe macOS system libraries and optional Homebrew tools

COMPRESS OPTIONS:
  -f, --format <fmt>      zip | tar | gz | bz2 | xz | aar | aea | dmg | 7z | zst | br
  -o, --output <path>     Output archive path (default: derived from input)
  -l, --level <0..5>      Store (0), Fastest (1), Fast (2), Normal (3), Max (4), Ultra (5)
      --split <size>      Split output (e.g. 5MB, 100MiB). Warns on raw byte-splits
  -p, --password-stdin    Read password from stdin (first line, no trailing newline)
      --password-fd <fd>  Read password from open file descriptor (recommended for GUIs)
      --aes256            Require genuine AES-256 encryption (fail closed if unavailable)
      --keep-mac-meta     Keep ._* / .DS_Store / __MACOSX (default: excluded)
      --no-verify         Skip post-compression integrity check
      --trash             Move source items to Trash ONLY after verified success
      --separate          Archive each input item separately

EXTRACT / LIST / TEST OPTIONS:
  -C, --dir <path>        Destination directory for extraction (default: current dir)
      --only <glob>...    Selective extraction (repeatable; path-traversal checked)
      --flat              Extract without creating a wrapper folder
      --overwrite         Overwrite existing files (default: fail / skip safely)

OUTPUT & DIAGNOSTICS:
      --json              Emit newline-delimited JSON (NDJSON) events to stdout
  -q, --quiet             Suppress stderr progress bar and informational notices
  -v, --verbose           Print backend choice, sanitized argv, and timing
      --no-color          Disable ANSI colors (auto-disabled when NO_COLOR set or non-TTY)
  -h, --help              Show this help text
      --version           Show bld version and Blood toolchain pin

NOTE: Passwords are NEVER accepted as command-line arguments (to avoid ps leakage).
```

### 8.2 Interactive Progress Bar (`stderr`, TTY only)
Automatically suppressed when `--quiet`, `--json`, or `stderr` is not a TTY (`isatty(STDERR_FILENO) == 0`). Uses ANSI crimson accent (`#d8152d` truecolor when `COLORTERM` supports it, basic red otherwise; omitted under `NO_COLOR`):
```text
project.zip  [██████████████░░░░░░░░]  64%  128.4/200.6 MB  184 MB/s  ETA 0:01  src/core/engine.blood
```
* Updates throttled to `≤15 Hz` to avoid terminal I/O bottlenecking compression.
* Truncates trailing filename from the front (`…/core/engine.blood`) to stay within terminal column width (`TIOCGWINSZ`).
* For indeterminate/streaming jobs, renders a pulsing 4-block shuttle bar with elapsed time + bytes processed.
* Final summary line on completion:
  ```text
  ✓ project.zip  200.6 MB → 84.2 MB (58.0% saved)  verified  1.12s  [libarchive]
  ```

### 8.3 `--json` NDJSON Contract (`stdout`)
Every line is a self-contained JSON object (`schema: 1`). GUI (`bld.app`) and scripts can consume this stream directly without scraping human text. **Passwords are never emitted.**

* **Event — Job Start:**
  ```json
  {"schema":1,"event":"start","op":"compress","format":"zip","backend":"libarchive","inputs":["./src"],"output":"./src.zip","argv":["libarchive","zip","--level=3","--exclude-mac-meta"],"encrypted":false}
  ```
* **Event — Progress (throttled ≤10 Hz):**
  ```json
  {"schema":1,"event":"progress","bytes_done":134637158,"bytes_total":210344345,"percent":64.0,"rate_bps":192937984,"current":"src/core/engine.blood"}
  ```
* **Event — Archive Listing Entry (`bld list --json`):**
  ```json
  {"schema":1,"event":"entry","path":"src/main.blood","is_dir":false,"size":18432,"packed":5214,"ratio":0.717,"encrypted":true,"encryption":"aes-256","mtime":"2026-12-24T19:10:00Z","method":"deflate","unsafe_path":false}
  ```
* **Event — Warning:**
  ```json
  {"schema":1,"event":"warning","code":"RAW_BYTE_SPLIT","message":"TAR uses raw byte splits (.001/.002); concatenate before extracting in other tools."}
  ```
* **Event — Result (always final line):**
  ```json
  {"schema":1,"event":"done","ok":true,"exit_code":0,"output":"./src.zip","bytes_in":210344345,"bytes_out":88290099,"ratio":0.580,"verified":true,"trashed":false,"elapsed_ms":1124,"warnings":0}
  ```
* **Event — Error:**
  ```json
  {"schema":1,"event":"error","code":"SEVENZIP_CRYPTO_MISSING","message":"Encrypted .7z creation requires 7zz (system libarchive ignores .7z passphrases).","hint":"brew install sevenzip","alternative":"zip","exit_code":4}
  ```

### 8.4 Exit Codes
| Code | Constant | Meaning |
| :--- | :--- | :--- |
| `0` | `OK` | Success (including Trash move if requested) |
| `1` | `GENERAL_ERROR` | Unexpected internal or runtime failure |
| `2` | `USAGE_ERROR` | Invalid flags, missing argument, bad `--split` size, unsupported combination |
| `3` | `IO_ERROR` | Input/output file missing, unreadable, disk full, or permission denied |
| `4` | `MISSING_TOOL` | Format or encryption requires an absent optional tool (`7zz`, `zstd`, `brotli`, `unrar`) |
| `5` | `UNSUPPORTED_OPTION` | Requested feature impossible for format (e.g., AES-256 on `TAR`) |
| `6` | `VERIFY_FAILED` | Archive integrity check failed *(originals strictly **not** trashed)* |
| `7` | `CRYPTO_ERROR` | Wrong password, corrupted encrypted header, or AES fail-closed refusal |
| `8` | `UNSAFE_PATH` | Zip Slip / `../` traversal / absolute path / escaping symlink blocked on extraction |
| `9` | `TRASH_FAILED` | Archive succeeded & verified, **but** moving source item(s) to Trash failed |
| `10` | `PARTIAL_BATCH` | Batch job (`--separate` / multi-item) completed with ≥1 failure |
| `130` | `CANCELLED` | Interrupted by `SIGINT` / Cancel (partial temp outputs cleaned up) |

---

## 9. Open Design Questions & Resolved Baseline Decisions
1. **Default Dock-drop behavior (Baseline set):** Default to **compress-panel staging** (View A, item queued for one-click confirm or immediate safe run via preference) on Dock drop for non-archives, and open **View B (Browse drawer)** immediately for archives.
2. **Display font fallback (Baseline set):** Load `/System/Library/Fonts/NewYork.ttf` when present on macOS; fall back cleanly to system serif (`NSFontDescriptorSystemDesignSerif`) / `NSFont.systemFontOfSize` if `NewYork.ttf` cannot be loaded.
3. **Phase 0 capability sync (Resolved):** Reconciled against [toolchain-report.md](file:///Users/swap/Developer/bld/docs/toolchain-report.md) — `ZIP` AE-2 AES-256 native via system `libarchive 3.7.4`, encrypted `.7z` gated on `7zz` (fail closed), `/usr/bin/aea` 17-char password minimum, `/usr/sbin/diskutil image create` for `.dmg`, `libcompression` codecs (`BROTLI`, `LZ4`, `LZFSE`, `LZMA`, `ZLIB`, `LZBITMAP`, `LZRAVEN`, `LZMESH`), explicit `/opt/homebrew/bin` probing for `zstd`, measured ~83–101 KB arm64 baseline sizes, and `codesign --force --sign -` required after `strip`.
