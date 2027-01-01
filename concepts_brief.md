# bld — Concepts Brief

* **Author:** Swapnil
* **Date:** 2026-12-25
* **Target:** macOS arm64, Linux x86_64, Windows x86_64 (GUI is macOS-only; CLI is cross-platform)
* **Local Repo State:** `/Users/swap/Developer/bld` contains only `.gitignore` (ignores `ss`) and `ss/keka.png` (Keka UI reference screenshot). `blood` CLI is not installed yet.
* **Status:** Draft brainstorm (pre-spike; Blood FFI/binary sizes and macOS 27.3 `libarchive` capabilities are not yet measured locally).

## Overview

`bld` proposes an archiving and compression tool modeled on Keka (`ss/keka.png`) and WinRAR, written in pre-alpha `anomalyco/blood` (latest tagged release observed: `v0.0.22`) with minimal C/Objective-C shims. The CLI targets macOS, Linux, and Windows; the GUI (`bld.app`) is macOS-only (AppKit + Metal, referencing `cyriltovena/leech`). Instead of bundling codecs, it links system `libarchive` / `libcompression` (macOS) or `libarchive` (Linux), shells out to platform tools (`/usr/bin/aa`, `/usr/bin/hdiutil`, `/usr/sbin/diskutil` on macOS; `gio`/`trash` on Linux), and optionally detects user-installed tools (`7zz`, `zstd`, `brotli`, `unrar`).

`ss/keka.png` shows the target surface: compression slider (`Store`, `Fast`, `Normal`, and higher ticks hidden behind the menu), `Split` size input, `Password` / `Repeat`, `Use AES-256 encryption`, `Exclude Mac resource forks`, `Verify compression integrity`, `Delete file(s) after compression` (requested as move-to-Trash), `Archive items separately`, and 16 formats (`7Z`, `ZIP`, `TAR`, `ZSTD`, `GZIP`, `BZIP2`, `XZ`, `LZIP`, `LZ4`, `BROTLI`, `LRZIP`, `AAR`, `SNAPPY`, `WIM`, `DMG`, `ISO`) with `⌃⇧` shortcuts.

## Analysis

### Critique First (Deduplicated Across All 7 Lenses)

#### 1. Contrarian / YAGNI (`egm-design`)
* **Two unproven bets stacked together:** Building a full archiving utility and building it on a custom Metal GUI in a pre-alpha language (`blood` v0.0.22, no stability guarantee before 1.0) multiplies risk. Most bugs will come from toolchain/FFI gaps, AppKit/Metal glue, and format edge cases—not compression math.
* **Format sprawl exceeds v1 value:** Supporting all 16 formats from `ss/keka.png` (`LZIP`, `LRZIP`, `SNAPPY`, `WIM`, `DMG`, `ISO`, etc.) creates a large option matrix where slider levels, passwords, AES-256, split volumes, and archive browsing behave differently or fail per format. Start with a strict core set (`ZIP`, `TAR`, `TAR.GZ`/`TAR.XZ`/`TAR.BZ2`, `AAR`/`AEA`, plus optional `7Z`/`ZSTD` detection) and hide unsupported formats rather than exposing dead menu items.
* **Custom Metal GUI for a form window is over-engineered:** `cyriltovena/leech` uses Metal because it renders 3D/flat hierarchical disk maps with liquid effects. `bld`'s Keka-style screen is a 350px-wide control panel with a slider, dropdown, text fields, checkboxes, and a table for archive browsing. Writing text input, password masking (`NSSecureTextField` semantics, autofill/clipboard rules), accessibility (VoiceOver), keyboard focus rings, drag-and-drop highlighting, and native menus inside a Metal renderer costs more code and bugs than using AppKit (`NSWindow`/`NSView`) or a tiny shader backdrop behind native AppKit controls.
* **CLI + GUI + core engine before a single end-to-end archive works:** Do not scaffold three targets until a single CLI round-trip proves Blood can link system C libraries cleanly and handle real error paths.

#### 2. Platform, FFI & Format Reality (`egm-codebase-details`)
* **Unverified Blood C/ObjC FFI surface:** Blood enforces zero `unsafe` blocks in user code. Public docs for arbitrary third-party C/ObjC FFI are sparse and evolving, and `v0.0.22` tightened private field access across packages (`sealed_field_read`). Trusted native FFI runs unsandboxed with full host privileges—putting heavy C shims under Blood removes Blood's main memory-safety premise while adding a two-language ABI boundary.
* **Stock macOS `libarchive` lags upstream and breaks assumptions:** Historically, `/usr/lib/libarchive.2.dylib` is customized and older than Homebrew's keg-only `libarchive`—lacking native `zstd` support and with limited `lz4` support. In addition, Apple SDK headers mark parts of legacy `libarchive` deprecated (`archive_read_support_compression_*` vs `filter_*`). Exact capabilities on macOS 27.3 must be probed locally before design lock.
* **AES-256 ZIP creation is a hidden cliff:** `libarchive`'s ZIP writer has historically not provided straightforward, WinZip-compatible AES-256 writing out of the box (often limited to weak ZipCrypto unless custom crypto or external tools are used). `CommonCrypto` handles hashing/AES primitives, not ZIP container encryption framing, HMAC-SHA1-80 authentication, PBKDF2-HMAC-SHA1 key derivation, and WinZip extra-field headers (`0x9901`). Writing custom ZIP AES-256 framing by hand is a high-risk crypto task; Blood's `std.crypto` is explicitly unaudited pre-alpha and should not be used for passwords or encryption.
* **`libcompression` only covers raw streams, not containers:** `Compression.framework` / `libcompression` handles `LZFSE`, `LZ4`, `ZLIB`, `LZMA` raw compression/decompression, not archive headers, metadata, paths, or encryption. Pairing it with `tar` or `/usr/bin/aa` + `/usr/bin/aea` works on macOS, but `.aar`/`.aea` is Apple-specific and not readable by stock Windows/Linux tools.
* **Split volumes do not compose cleanly across backends:** Byte-splitting a `.tar.gz` into `.001/.002` breaks standalone archive tools unless concatenated first, whereas `.zip` multi-volume (`.z01/.zip`) and `.7z.001` have format-specific headers and central directory placement. Mixing raw byte-splits with format-native splits causes silent incompatibility with WinRAR, 7-Zip, and Keka.
* **Archive browsing + selective extraction limits:** Streaming formats (`tar.gz`, `tar.xz`, `tar.bz2`, `tar.zst`) require full linear decompression to list or extract one file. Random-access browsing only works well for `ZIP`, `7Z`, `RAR`, and `AAR`. Calling external CLIs (`unrar`, `7zz`, `hdiutil`) adds fragile stdout parsing (locale, whitespace, unicode filenames, symlinks, encrypted header prompts, non-standard exit codes).
* **macOS metadata / resource fork edge cases:** "Exclude Mac resource forks" means more than skipping `._*` filenames—it includes `.DS_Store`, `__MACOSX/`, extended attributes (`xattr`, quarantine, Finder info), and `COPYFILE_DISABLE=1` / `--no-mac-metadata` / `--disable-copyfile` differences across `libarchive`, `ditto`, `aa`, and `7zz`. Preserving resource forks via `ditto` or AppleDouble conflicts with cross-platform clean ZIPs.
* **Destructive post-compression action:** Moving originals to Trash must only happen after exit code 0, all split parts flushed and closed, and integrity verification passing (if enabled). Symlinks, files modified mid-archive, read-only permissions, and multi-item partial failures need explicit per-item rollback/abort rules so originals are never trashed on failure.
* **No command-injection or zip-slip bugs:** Spawning `/usr/bin/aa`, `/usr/bin/hdiutil`, `7zz`, `zstd`, `brotli`, or `unrar` must use `argv` arrays (`posix_spawn`), never shell strings, and pass passwords over stdin/fd/pipe where supported (never on argv, where `ps` exposes them). Extraction must canonicalize paths and block `../` traversal, absolute paths, and symlink escapes (Zip Slip).

#### 3. Cost, Memory & Binary Economics (`egm-zoom-out`)
* **The Keka comparison measures different things:** Keka's 1.46 MB GUI shell + ~21 MB bundled codecs is self-contained and works offline on any Mac with guaranteed codec versions. Dropping bundled codecs to chase the lowest possible binary size does not eliminate those 21 MB—it shifts them onto the user's Homebrew setup (or removes features when missing).
* **Real binary cost floor is Blood runtime + LLVM codegen + AppKit/Metal shim:** Blood targets lean binaries, though pre-alpha stdlib codegen has had documented bloat cases. Exact arm64 Mach-O size of a stripped Blood "hello world", Blood + `libarchive` shim, and Blood + Metal/AppKit GUI is currently unknown. Measure before setting size targets.
* **Memory ceiling for streaming and browsing:** Buffering an entire archive in memory will crash on multi-GB archives. Both CLI and GUI need fixed-size streaming buffers (e.g., 64 KB–4 MB) and bounded in-memory entry lists (or pagination/virtualized table) when browsing archives with 100k+ files.
* **Password/encryption subprocess risk vs. memory hygiene:** Passing passwords via CLI args leaks them; holding plaintext passwords longer than needed in Blood/ObjC heap strings prevents zeroing on drop.

#### 4. UX & Developer Ergonomics (`egm-comprehension`)
* **Metal UI traps for macOS desktop apps:** Password fields (no password-manager/Secure Input/VoiceOver unless backed by `NSSecureTextField`), drag-and-drop from Finder onto window and Dock icon (`application:openFiles:` / `NSDraggingDestination`), Finder file associations (`UTExportedTypeDeclarations` / `CFBundleDocumentTypes` in `Info.plist`), and native menu shortcuts (`⌃⇧Z`, etc.) all require AppKit integration anyway.
* **Label mismatch between screenshot and behavior:** `ss/keka.png` literally says `Delete file(s) after compression`, while the spec asks to **move source files to Trash**. Label the checkbox `Move file(s) to Trash after compression` (or match Keka's clarity with a tooltip) so users know what happens and understand Trash is reversible.
* **Option visibility must match the selected format:** In Keka (`ss/keka.png`), `Use AES-256 encryption` greys out when no password is set. `bld` must go further and disable/explain unsupported combinations per format (e.g., `TAR` has no native password/encryption; `GZIP` is single-file unless wrapped in `TAR`; `DMG` via `hdiutil` does not use Keka's `Store..Ultra` slider the same way; `7Z` missing when `7zz` is absent). Never fail silently or ignore a checked box (especially encryption).
* **Two-window vs. single-window mental model:** Keka's panel is a drop-to-compress box; WinRAR is an archive browser/extractor. Combining both in one compact dark/red-and-black window needs an explicit mode switch (compress settings vs. archive contents table) plus clear progress, cancel, and error reporting—especially when an external tool is missing (show which `brew install` package enables the format, without making it look broken).
* **Developer ergonomics on Blood:** Zero prior Blood toolchain installed on the machine. `cyriltovena/leech` pins Blood `0.0.22` + Clang. Expect compiler churn, missing IDE/LSP polish, and manual debugging of C/ObjC shim ABI mismatches.

#### 5. Migration, Backward Compatibility & Format Interoperability (`egm-implementation-readiness`)
* **External tool version drift:** Optional Homebrew tools (`7zz`, `zstd`, `brotli`, `unrar`) are outside `bld`'s control; flags and output formats change across releases (and `unrar` is non-free/rarely preinstalled on Macs; `7zz` is `sevenzip` vs legacy `p7zip`). Without a capability/flag probe at startup and graceful fallback, updates break `bld`.
* **Archive interoperability guarantees:** Every archive `bld` creates should extract cleanly on stock macOS Archive Utility / `tar` / `unzip` (for `ZIP`/`TAR`), Keka, 7-Zip, and WinRAR. Document exact format contracts:
  * Never emit custom container headers masquerading as `.zip` or `.7z`.
  * Treat raw byte-splits (`.part1`/`.001`) explicitly and distinct from WinZip/7z native split volumes.
  * Test password-protected archives across at least two independent extractors (e.g., `7zz` and Windows/Keka conventions).
* **Pre-alpha Blood upgrade risk:** Blood has zero backward-compatibility guarantees prior to `1.0`. Pin the exact Blood release version (just as `leech` pins `0.0.22`) in repo docs/build scripts so the repo remains reproducible when upstream changes syntax or compiler flags.
* **No CI / test fixtures yet:** Need deterministic golden archives (unicode/NFC/NFD filenames, symlinks, hardlinks, spaces, empty dirs, `._*` + xattrs, encrypted ZIP/7Z/AEA, split volumes, corrupted checksums, path-traversal malicious zip) to power the planned independent reviewer fix loop.

#### 6. Observability, Debuggability & Long-Term Maintenance (`egm-structural`)
* **Clear boundary design prevents a brittle shim:** Keep the core engine pure Blood orchestration (job model, option validation, capability registry, path sanitization, Trash safety state machine, progress events) and isolate all unsafe/platform code behind a thin, stable C ABI shim (`shim_archive.c`, `shim_platform.m`, `shim_ui.m`). No raw `archive*` or ObjC pointers leaking into Blood.
* **Dual error/logging channel:** External CLI tools and `libarchive` return cryptic integers or stderr lines. Emit structured job diagnostics (backend chosen, exact sanitized command argv without password, exit status, bytes in/out, duration, warning list) via CLI `--verbose` / `--json` and a copyable log drawer in the GUI.
* **Maintenance tax of three layers:** Blood core + C/ObjC shims + Metal shaders + optional external CLI adapters means any single macOS release, Blood release, or Homebrew codec change can break a seam. Without automated integration tests against real files, drift will go unnoticed.
* **Repository hygiene:** `.gitignore` already excludes `ss`. Ensure test fixture archives, build artifacts, `.app` bundles, and `.dSYM`s are ignored before `git init` and pushing to GitHub. Check license constraints if inspecting/referencing `cyriltovena/leech` or Keka's UI/behavior, and do not copy proprietary icons or `unrar` code.
* **Observability of binary size:** Track stripped Mach-O sizes (`size`, `otool -L`, `ls -lh`) for both `bld` CLI and `bld.app` after every milestone so size creep from shaders, fonts, or Blood stdlib is caught immediately.

#### 7. Inventive Contradiction Elimination (`egm-inventive-catalyst`)
* **Contradiction 1: Smallest binary vs. broad format + real AES-256 support.**
  * *Resolution (Segmentation + On-Demand Capability):* Ship a tiny core linking only macOS system libraries (`libarchive`, `libcompression`, `libz`, `libbz2`, `liblzma`, `/usr/bin/aa`, `/usr/bin/aea`, `/usr/bin/hdiutil`, `/usr/bin/ditto`). Never fake unsupported cryptography or silently fall back to ZipCrypto. Expose non-system codecs (`7z`, `zstd`, `brotli`, `rar`) only through a unified runtime capability registry (`BackendSpec`: formats, read/write, encryption mode, split mode, browsing speed, required binary/path). If the user asks for AES-256 `.zip` without `7zz` installed, either offer `.aea` (Apple-native authenticated encryption via `/usr/bin/aea`) or guide a one-command install of `7zz`—never silently downgrade security.
* **Contradiction 2: Custom red-and-black Metal visual identity vs. native macOS text/accessibility/drag-drop correctness.**
  * *Resolution (Hybrid Layering):* Keep AppKit native controls (`NSButton`, `NSSlider`, `NSSecureTextField`, `NSTableView`, `NSPopUpButton`, `NSDraggingDestination`, standard menus/shortcuts) for every interactive element, accessibility tree, and Finder drop target, and place a minimal Metal shader surface strictly behind/around them for the red-and-black animated background, progress energy bar, and drop-zone visual feedback. Same visual signature as `leech`, a fraction of the code, zero custom text-engine bugs, tiny binary footprint.
* **Contradiction 3: Pre-alpha Blood safety & speed vs. mandatory C/ObjC shims.**
  * *Resolution (Process/FFI Boundary Separation):* Do not write complex codec state machines in either Blood or raw C. For high-risk parsing (untrusted archives, `unrar`, `7zz`, `hdiutil`, `aa`/`aea`), isolate behind subprocesses (`posix_spawn` + pipes + timeout/cancel) or a minimal, flat-struct C wrapper over `libarchive`/`libcompression`. Keep Blood responsible for validated job plans, safety invariants (no path traversal, no Trash before verify, no password in argv), and state transitions.
* **Contradiction 4: Keka simplicity vs. WinRAR archive browsing.**
  * *Resolution (Single-Surface Context Switch):* Default to the compact Keka-style drop/compress window on launch or when source files/folders are dropped. Automatically switch into a compact browse/extract drawer (virtualized entry table, checksum/size/ratio, selective extract button) when an archive file is dropped or opened from Finder.

## Goals vs. Non-Goals

* **In-Scope Goals (v1):**
  * Pin and verify an arm64 macOS `anomalyco/blood` toolchain build + minimal C/ObjC shim pattern.
  * Shared Blood core engine driving a standalone CLI (`bld`) and a small macOS app (`bld.app`) with Finder file associations and window/Dock drag-and-drop.
  * Zero bundled third-party codecs; rely on macOS SDK shared-cache libraries, system tools (`/usr/bin/aa`, `/usr/bin/aea`, `/usr/bin/hdiutil`, `/usr/bin/ditto`), and runtime-detected external tools (`7zz`, `zstd`, `brotli`, `unrar`).
  * Core guaranteed formats with zero external installs: `ZIP` (read/write), `TAR` + `GZIP`/`BZIP2`/`XZ`, `AAR`/`AEA` (Apple native encrypted option), `DMG` (via `hdiutil`).
  * Optional detected formats (gracefully disabled with install hint when absent): `7Z`, `ZSTD`, `BROTLI`, `RAR` (extract via `unrar` or `7zz` if supported).
  * Core features: archive browsing, selective extraction, compression-level slider (`Store..Ultra` mapped cleanly per backend), split volumes (with explicit distinction between format-native vs. raw byte-splits), password + AES-256 encryption (only where cryptographically genuine; never silent ZipCrypto fallback), exclude Mac resource forks (`._*`, `.DS_Store`, `__MACOSX`, xattrs), verify compression integrity, move source files to Trash *only after* verified success, archive items separately.
  * Automated test suite covering round-trip interoperability, Zip Slip rejection, encryption verification, Trash safety on error, and tracked stripped binary sizes.
* **Out-of-Scope Non-Goals (v1):**
  * Hard 1 MB binary cap (relaxed to "lowest practical", measured honestly per milestone).
  * Writing custom compression codecs or custom ZIP AES-256 framing/crypto in Blood (`std.crypto` is unaudited).
  * Full 16-format parity on day one (`LZIP`, `LRZIP`, `SNAPPY`, `WIM`, `ISO` deferred until core formats pass review).
  * Pure-Metal reimplementation of text inputs, password fields, scrollbars, tables, or Accessibility APIs.
  * Linux/Windows GUI ports (CLI supports macOS, Linux, and Windows; GUI is macOS-only AppKit/Metal).
  * Self-contained offline codec bundling (that is Keka's tradeoff; `bld` accepts external tool dependency instead).
  * Reimplementing RAR creation (proprietary format) or bypassing `unrar` licensing.

## Alternatives Weighed

| Option | Pros | Cons | Verdict |
| :--- | :--- | :--- | :--- |
| **A. Pure Blood + custom codecs/crypto** | Zero C shims, maximal Blood usage. | Blood `std.crypto` is unaudited; massive codec effort; high security/interop bug risk. | Rejected: unaudited crypto and disproportionate codec effort. |
| **B. Blood core + bundled static codecs (Keka model)** | Offline parity, predictable codec versions. | Adds ~20+ MB binary weight, complex static builds, ongoing CVE patching burden. | Rejected: conflicts with minimal binary size goal. |
| **C. Blood core + thin C/ObjC shim + system libs/tools + optional external tools + hybrid AppKit/Metal GUI** | Smallest practical footprint, keeps native macOS UX/accessibility/password fields, uses Metal for red-and-black aesthetic, refuses fake crypto. | Two-language FFI seam, external tool detection/version drift, depends on Blood v0.0.22 FFI maturity. | Selected baseline pending Phase 0 spike. |
| **D. Pure-Metal custom widget toolkit (Leech-style)** | Visually uniform GPU rendering. | High code/binary overhead for form controls, poor `NSSecureTextField`/VoiceOver/IME/drag-drop ergonomics. | Rejected for form/table UI. |
| **E. Swift/ObjC instead of Blood** | Zero pre-alpha compiler risk, direct `libarchive`/`AppleArchive`/Metal APIs, tiny binary via system Swift runtime. | Violates user's explicit goal of building from scratch in Blood. | Kept as fallback only if Phase 0 Blood FFI spike fails. |

## Key Decisions & Staging for Next Steps

### Key Architectural Decisions
1. **Fail closed on encryption:** Never silently substitute ZipCrypto or unencrypted output when AES-256 is requested. Require a genuine backend (`7zz` for AES-256 `.zip`/`.7z`, or `/usr/bin/aea` for Apple-native authenticated archives).
2. **Backend Capability Registry:** Every format entry explicitly declares: `can_read`, `can_write`, `can_browse_fast`, `encryption_modes`, `split_mode` (`native` | `byte_split` | `none`), `level_map` (`Store..Ultra`), `requires_tool`, and `mac_metadata_flag`. GUI controls and CLI validation both read this single table.
3. **Safety Invariants in Core:**
   * Passwords never passed on argv; never logged.
   * No shell invocation (`posix_spawn` argv arrays only).
   * Path traversal / symlink escape checks mandatory on extraction.
   * Move-to-Trash runs strictly as the final step after archive close + integrity check; failure leaves originals untouched.
   * Rename UI label clarity: `Move file(s) to Trash after compression`.
4. **Hybrid AppKit + Metal GUI:** Native AppKit controls + `NSDraggingDestination` + `Info.plist` document types, layered over a compact red-and-black Metal background/progress view.
5. **Pin Blood Version:** Lock exact Blood version (currently `0.0.22` unless a newer release is vetted during install) and record stripped binary sizes from milestone 1 onward.

### Staged Execution Plan
* **Phase 0 — Toolchain & Capability Spikes (before scaffolding full app):**
  1. Install `anomalyco/blood` (record exact version) and inspect `cyriltovena/leech`'s Blood↔C/ObjC/Metal build pattern.
  2. Probe macOS 27.3 `/usr/lib/libarchive.2.dylib`, SDK headers, `libcompression`, `/usr/bin/aa`, `/usr/bin/aea`, `/usr/bin/hdiutil`, `/usr/bin/ditto` (exact formats, zstd/lz4/zip-AES support, deprecation flags).
  3. Build and link a 1-file Blood → C shim calling `libarchive` (create + list + extract a `.tar.gz`), measure stripped Mach-O size, and verify `otool -L`.
  4. Initialize git repo (`git init`), tighten `.gitignore` (`ss`, build output, `.app`, `.dSYM`, temp fixtures).
* **Phase 1 — Shared Core Engine & Standalone CLI (`bld`):**
  * Implement capability registry, `posix_spawn` runner, safe extraction path validator, `Store..Ultra` mapping, resource-fork exclusion, split-volume writer (explicitly distinguishing native vs byte-split), integrity verifier, Trash helper, and `--verbose` / `--json` diagnostics.
  * Cover core formats (`ZIP`, `TAR`+`GZ`/`BZ2`/`XZ`, `AAR`/`AEA`, `DMG`) + optional detected `7zz`/`zstd`/`brotli`/`unrar`.
  * Build deterministic fixture suite and automated round-trip tests (including hostile zip-slip archive and failure-does-not-trash test).
* **Phase 2 — Compact GUI (`bld.app`):**
  * Thin ObjC/AppKit window + `NSTableView` archive browser + Metal red-and-black shader backdrop/progress canvas.
  * Window + Dock drag-and-drop, Finder file associations (`Info.plist`), keyboard shortcuts, dynamic per-format control enabling, password mismatch check, missing-tool hint popover, cancel button, copyable error log.
* **Phase 3 — Independent Reviewer Fix Loop & GitHub Release Prep:**
  * Run adversarial audit covering: password leakage, argv/shell injection, Zip Slip, Trash safety, external-tool absence/errors, stripped binary size regression, and cross-tool extraction checks (`tar`, `unzip`, `7zz`, Archive Utility).
  * Fix all blocker/major findings, document exact backend matrix and known limits in `README.md`, then prepare for push.

## Unresolved Objections & Risks for the User

1. **AES-256 `.zip` without `7zz` installed:** Stock macOS `libarchive` and `zip -e` do not reliably write WinZip-compatible AES-256 `.zip` files, and Blood's `std.crypto` is unaudited. Decide whether `bld` should (a) block and prompt `brew install sevenzip`, (b) redirect to `.aea` (Apple-native authenticated encryption via `/usr/bin/aea`, macOS-only), or (c) relax the no-bundling rule to ship one small helper.
2. **Pure-Metal UI vs. Hybrid AppKit + Metal:** Copying `leech`'s GPU-rendered widget style conflicts with low binary size, native macOS password fields (`NSSecureTextField`), VoiceOver, IME, and reliable drag-and-drop. Confirm whether a hybrid shell (native AppKit controls over a custom red-and-black Metal backdrop/progress surface) is acceptable, or if custom Metal-drawn widgets are required.
3. **Blood FFI viability on v0.0.22+:** Because Blood is pre-alpha with zero `unsafe` blocks and limited public C/ObjC FFI docs, Phase 0 could reveal friction or runtime/linker bloat when binding both `libarchive` and AppKit/Metal. Set a stop/pivot criterion if a minimal Blood→C→AppKit/Metal prototype fails to compile cleanly (e.g., thin ObjC/C GUI driving the Blood CLI, vs. C/Swift rewrite).
