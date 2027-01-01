[![BloodPkg](https://bloodpkg.org/badge/suwupnil/bld.svg)](https://bloodpkg.org/pkg/suwupnil/bld/)

<div align="center">

<h1>bld<span style="color:#d8152d">.</span></h1>

<p><strong>A stupidly fast, minimal archiver written in <a href="https://blood-lang.org">Blood</a>.</strong></p>

<p>
  <a href="https://bldzip.web.app"><strong>Website</strong></a> ·
  <a href="https://bldzip.web.app/#film"><strong>Launch Film</strong></a> ·
  <a href="#install"><strong>Install</strong></a> ·
  <a href="#benchmarks"><strong>Benchmarks</strong></a> ·
  <a href="#gallery"><strong>Gallery</strong></a> ·
  <a href="https://github.com/suwupnil/bld/releases/latest"><strong>Releases</strong></a>
</p>

<p>
  <img alt="Blood 0.0.22" src="https://img.shields.io/badge/Blood-0.0.22-d8152d?style=flat-square&labelColor=0b0809">
  <img alt="macOS arm64" src="https://img.shields.io/badge/macOS-arm64-2a2123?style=flat-square&labelColor=0b0809">
  <img alt="Linux x86_64" src="https://img.shields.io/badge/Linux-x86__64-2a2123?style=flat-square&labelColor=0b0809">
  <img alt="Windows x86_64" src="https://img.shields.io/badge/Windows-x86__64-2a2123?style=flat-square&labelColor=0b0809">
  <img alt="CLI 317.4 KB" src="https://img.shields.io/badge/CLI-317.4%20KB-b81128?style=flat-square&labelColor=0b0809">
  <img alt="GUI 493.6 KB" src="https://img.shields.io/badge/GUI-493.6%20KB-b81128?style=flat-square&labelColor=0b0809">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-382c2e?style=flat-square&labelColor=0b0809">
</p>

<br>

<a href="https://bldzip.web.app/#film">
  <img src="docs/images/demo-preview.gif" alt="bld 60 fps WebGL2 shader launch film preview — click to watch with audio on bldzip.web.app" width="880">
</a>

<p><sub>60 fps launch film preview — <a href="https://bldzip.web.app/#film"><strong>watch the full 1080p film with audio on bldzip.web.app</strong></a> · zero bundled codecs, zero Homebrew runtime dependencies, fail-closed security.</sub></p>

</div>

---

Inspired by **Keka**'s compact drop-to-compress ergonomics, **WinRAR**'s archive browser, and **Leech**'s obsidian/blood-red visual language.

> **Status:** Built on pre-alpha `anomalyco/blood` **v0.0.22**. The **CLI** builds for **macOS arm64, Linux x86_64, and Windows x86_64** (Windows archive ops currently stubbed pending a native backend). The **GUI** (`bld.app`) is **macOS-only** (AppKit + Metal). Host reference: macOS 27.3, Xcode Apple clang 21. `blood` has no stability guarantees before `1.0`, so the toolchain version is pinned explicitly.

## Install

### Homebrew (recommended)

```sh
brew install suwupnil/tap/bld
```

Installs the `bld` CLI to your `PATH` and places `bld.app` in the Homebrew prefix. To add the GUI to `/Applications`:

```sh
ln -s "$(brew --prefix bld)/bld.app" /Applications/bld.app
# or copy it instead:
# cp -R "$(brew --prefix bld)/bld.app" /Applications/bld.app
```

*(Ad-hoc signed arm64 binary — if macOS Gatekeeper prompts on first GUI launch, run `xattr -dr com.apple.quarantine "$(brew --prefix bld)/bld.app"`.)*

### Linux & Windows

Prebuilt CLI binaries for Linux x86_64 and Windows x86_64 are attached to each [GitHub Release](https://github.com/suwupnil/bld/releases/latest). On Linux, install `libarchive` (`apt install libarchive-dev` on Debian/Ubuntu); the CLI delegates optional codecs (`zstd`, `brotli`, `lz4`, `7zz`, `unrar`) to system binaries when present.

> **Windows note:** archive operations are currently stubbed (`BLD_ERR_UNSUPPORTED`) pending a native Win32 backend. The CLI compiles and runs, but compress/extract return unsupported.

### Build from Source

Requires Blood `0.0.22` and a C toolchain (Clang 16+):

```sh
curl -fsSL https://raw.githubusercontent.com/anomalyco/blood/main/tools/install/install.sh | sh -s -- --version 0.0.22
export PATH="$HOME/.blood/bin:$PATH"

git clone https://github.com/suwupnil/bld.git
cd bld
./build.sh          # CLI + GUI (macOS)
./build.sh --cli-only   # CLI only (Linux/Windows)
```

On **macOS**, outputs stripped, ad-hoc signed `dist/bld` (CLI) and `dist/bld.app` (macOS app bundle with `Info.plist`, `AppIcon.icns`, and `bld_shaders.metal`). On **Linux/Windows**, outputs `dist/bld` / `dist/bld.exe` (CLI only; GUI is macOS-only).

```sh
cp dist/bld /usr/local/bin/bld       # or ~/.local/bin/bld
# macOS only:
cp -R dist/bld.app /Applications/bld.app
```

---

## Benchmarks

Real-world **390 MB folder** compressed at **max compression**:

| Archiver | Elapsed Time | Output Size | Relative Speed |
| :--- | ---: | ---: | ---: |
| **`bld`** | **`24.27 s`** | `132 MB` | **`3.3× faster`** |
| **Keka** | `1:20.03` | `128 MB` | `1.0×` |

> **Honest throughput-vs-ratio note:** On this 390 MB max-compression test, Keka produced an archive ~3% smaller (`128 MB` vs `132 MB`) while taking `3.3×` longer (`80.03 s` vs `24.27 s`). `bld` links macOS's system `libarchive` / `libcompression` directly for fast streaming throughput with zero bundled codec bloat.

---

## Measured Binary Sizes

Apple Silicon (`arm64`), built with `blood build --release --opt z --lto full`, `strip`, and `codesign --force --sign -`:

| Target / Artifact | Stripped + Signed Size | Runtime Linkage (`otool -L`) |
| :--- | ---: | :--- |
| **`dist/bld` (CLI)** | **`325,056 B` (`317.4 KB`)** | `/usr/lib/libarchive.2.dylib`, `/usr/lib/libcompression.dylib`, `/usr/lib/libSystem.B.dylib` |
| **`dist/bld.app/Contents/MacOS/bld` (GUI binary)** | **`505,424 B` (`493.6 KB`)** | Apple system frameworks (`AppKit`, `Foundation`, `Metal`, `QuartzCore`, `UniformTypeIdentifiers`, `CoreFoundation`, `CoreGraphics`, `ImageIO`) + `libobjc`, `libarchive.2.dylib`, `libcompression.dylib`, `libSystem.B.dylib` |
| **`dist/bld.app` (complete bundle)** | **`908 KB`** | Includes `Info.plist`, `AppIcon.icns`, and `bld_shaders.metal` |
| `macos/AppIcon.icns` (11 PNG sizes, 16–1024px) | `348,643 B` (`340.5 KB`) | Bundled resource |

Zero Homebrew runtime dylibs required. *(Optional CLI codecs like `7zz`, `zstd`, `brotli`, and `unrar` are probed at runtime.)*

---

## Gallery

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/images/compress-empty.png" alt="Compact Compress window" width="260"><br>
      <sub><strong>Compact Compress</strong><br>6-stop slider, <code>⌃⇧</code> format picker, AES-256 &amp; safe Trash toggles</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/images/fluid-rising.png" alt="Full-window rising blood fluid progress" width="260"><br>
      <sub><strong>Rising Blood Fluid</strong><br>Marbled Metal liquid fill rising behind the UI (58%)</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/images/fluid-celebrate.png" alt="Celebration reveal overlay" width="260"><br>
      <sub><strong>Celebration Reveal</strong><br>Full crimson glass overlay with size, elapsed time &amp; savings</sub>
    </td>
  </tr>
</table>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/browse-map-clean.png" alt="Leech blood-tank treemap overview" width="430"><br>
      <sub><strong>Leech Blood-Tank Treemap</strong><br>GPU-instanced marbled plasma tanks with obsidian headspace &amp; meniscus waves</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/browse-map-leech.png" alt="Selected tile white rim and detail card" width="430"><br>
      <sub><strong>Cursor Wake &amp; Detail Card</strong><br>White selected rim, cursor-reactive wave wake &amp; one-click extract card</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/browse-list.png" alt="Archive Browse List with Zip-Slip badges and real ZIP ratios" width="430"><br>
      <sub><strong>Browse List &amp; Zip-Slip Guard</strong><br>Real per-entry ZIP/ZIP64 packed sizes, ratios, CJK paths &amp; blocked <code>SLIP</code> badges</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/logs-drawer.png" alt="Scrubbed diagnostics Console Logs drawer" width="430"><br>
      <sub><strong>Console Logs Drawer</strong><br>Live scrubbed command trace, Metal device info, copy &amp; save diagnostics</sub>
    </td>
  </tr>
</table>

---

## Highlights

- **Tiny native footprint:** Links directly against macOS shared-cache libraries (`/usr/lib/libarchive.2.dylib`, `/usr/lib/libcompression.dylib`, system frameworks) instead of bundling ~20+ MB of static codecs.
- **Hybrid AppKit + Metal GUI (`bld.app`):** Native AppKit controls (`NSSecureTextField`, `NSTableView`, `NSSlider`, VoiceOver, IME, Finder drag-and-drop) layered over procedural marbled blood Metal shaders (`bld_shaders.metal`) with instanced blood-tank treemap tiles, cursor-reactive wakes, flat fallback when Metal is unavailable, and full Reduce Motion support.
- **Real WinZip AES-256 `.zip` out of the box:** macOS 27.3's system `libarchive 3.7.4` natively writes and reads WinZip AE-2/AE-1 AES-256 (`0x9901` extra field, strength `3`) without needing `7zz`.
- **Fail-closed cryptography:** Refuses to downgrade AES-256 to legacy ZipCrypto, refuses to invoke `libarchive` for encrypted `.7z` (which silently ignores passphrases), and validates `/usr/bin/aea` profile 5's 17-character minimum password length before launch.
- **Safe defaults:** Excludes macOS metadata (`._*`, `.DS_Store`, `__MACOSX/`, extended attributes) by default, blocks Zip Slip / traversal / symlink escapes before writing any byte, keeps passwords out of `argv` and logs, and only moves originals to Trash *after* verified success and `lstat` identity confirmation.

---

## Format & Encryption Matrix

Measured on macOS 27.3 arm64 (`/usr/lib/libarchive.2.dylib` 3.7.4 + SDK `libcompression` + system CLIs).

| Format | Extension(s) | Read | Write | Fast Browse | Encryption | Split Mode | Backend |
| :--- | :--- | :---: | :---: | :---: | :--- | :--- | :--- |
| **ZIP** | `.zip`, `.zipx` | Yes | Yes | Yes | **WinZip AE-2/AE-1 AES-256** (native)¹ | Raw byte-split `.001`⁵ | `libarchive 3.7.4` |
| **TAR** | `.tar` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` |
| **TAR.GZ** | `.tar.gz`, `.tgz` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` (`zlib`) |
| **TAR.BZ2** | `.tar.bz2`, `.tbz2`, `.tbz` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` (`bz2lib`) |
| **TAR.XZ** | `.tar.xz`, `.txz` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` (`liblzma`) |
| **GZIP** | `.gz`, `.gzip` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` |
| **BZIP2** | `.bz2`, `.bzip2` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` |
| **XZ** | `.xz` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` |
| **LZIP** | `.lz`, `.lzip` | Yes | Yes | No | None | Raw byte-split `.001` | `libarchive 3.7.4` |
| **XAR** | `.xar` | Yes | Yes | Yes | None | None | `libarchive 3.7.4` |
| **ISO** | `.iso` | Yes | Yes | Yes | None | None | `libarchive 3.7.4` (256 KB buf) |
| **LZ4** | `.lz4` | Yes | Yes | No | None | Raw byte-split `.001` | `libcompression` |
| **BROTLI** | `.br`, `.brotli` | Yes | Yes | No | None | Raw byte-split `.001` | `libcompression` |
| **LZFSE** | `.lzfse` | Yes | Yes | No | None | Raw byte-split `.001` | `libcompression` |
| **AAR** | `.aar` | Yes | Yes | Yes | None | None | `/usr/bin/aa` |
| **AEA** | `.aea` | Yes | Yes | No | **AES-256-GCM / scrypt** (≥17-char pw)² | None | `/usr/bin/aea` |
| **DMG** | `.dmg` | Yes | Yes | No | AES-256 (`--encrypt --stdinpassphrase`) | None | `/usr/sbin/diskutil image create`³ |
| **7Z** | `.7z` | Yes | Yes | Yes | **Fail-closed** (`BLD_ERR_UNSUPPORTED`)⁴ | Raw byte-split `.001`⁵ | `libarchive` (plain) / `7zz` (read/list) |
| **ZSTD** | `.zst`, `.tar.zst`, `.tzst` | Opt | Opt | No | None | Raw byte-split `.001` | Detected `zstd` (`brew install zstd`) |
| **RAR** | `.rar` | Opt | No | Yes | Extract prompt only | None | Detected `unrar` / `libarchive` |

1. **ZIP AES-256 interop note:** `libarchive 3.7.4` writes standard WinZip AE-2/AE-1 (`0x9901`, strength `3`, `compress_type = 99`). Stock macOS `/usr/bin/unzip 6.00` cannot decrypt AES-256 (`Unk:099`); extract with `bld`, Keka, 7-Zip, or WinRAR.
2. **AEA password & scope rule:** `/usr/bin/aea` profile 5 (`scrypt`) strictly rejects passwords ≤16 characters and encrypts a single file (use `-f aar` for directories). `bld` enforces both checks before launching `aea` and passes the secret via a wiped mode-`0600` temp file.
3. **DMG tool:** Uses `/usr/sbin/diskutil image create` to avoid macOS 27.3 deprecation warnings on `hdiutil create`.
4. **Encrypted `.7z` trap (fail-closed):** System `libarchive 3.7.4` silently ignores `archive_write_set_passphrase` on `7zip` (`enc=0`). Encrypted `.7z` creation currently **fails closed** (`BLD_ERR_UNSUPPORTED`) even if `7zz` is installed; use WinZip AES-256 `.zip` or `.aea` for encrypted archives today.
5. **Split volume format:** All split-enabled formats (`zip`, `tar`, `tar.*`, `7z`, and raw streams) emit **raw byte-split volumes** (`.001`, `.002`, …). Rejoin with `bld rejoin <file.001> -o <archive>` (or `cat`) before opening in other archive tools.

### Optional Homebrew Tools

```sh
brew install sevenzip   # Enables unencrypted .7z read/write/browse (encrypted .7z create fails closed)
brew install zstd       # Enables .zst and .tar.zst
brew install brotli     # Optional CLI complement to SDK libcompression brotli
brew install rar        # Optional RAR extraction
```

---

## Security Invariants

1. **Fail-closed encryption:** Never silently emits unencrypted output or weak PKZip 2.0 (`ZipCrypto`) when `--aes256` is requested. Missing `7zz` or short `aea` passwords return explicit non-zero errors with zero partial archive written.
2. **Zero shell invocation:** External tools run strictly via `posix_spawn` with `argv` arrays (`native/shim_platform.c`), never `sh -c`.
3. **Secret hygiene:** Passwords are delivered via `stdin` pipe or wiped mode-`0600` temp files (never `argv` for child processes), scrubbed from diagnostics/NDJSON/`--verbose` output, and zeroized in memory via `std.text.zeroize`.
4. **Zip Slip & traversal defense:** Extraction validates every entry path in both Blood core and C shim (rejects empty paths, NUL bytes, control chars, leading `/`, `\`, Windows drive prefixes, `..` segments, and escaping symlink targets) and opens output files with `O_NOFOLLOW` + ancestor symlink checks before writing any byte.
5. **Trash safety state machine:** Moving originals to macOS Trash (`--trash` / *Move file(s) to Trash after compression*) runs **only** when archive exit code is `0`, all split parts are flushed and closed, integrity verification passed (when enabled), and `lstat` device/inode/mtime match the pre-compression snapshot.
6. **Bounded memory streaming:** Fixed 256 KB streaming buffers; archive browsing uses bounded callbacks and virtualized `NSTableView` rows.

---

## CLI Quick Reference

```sh
# Check version & live probed formats (JSON)
bld --version
bld formats --json

# Compress with WinZip AES-256 (password via stdin, never argv)
printf '%s\n' "$SECRET" | bld compress -f zip --aes256 --password-stdin --verify -o out.zip ./src

# Compress with level slider (0=Store .. 5=Ultra) and split into 10 MB parts
bld compress -f tar --split 10MB -o backup.tar ./folder
bld rejoin backup.tar.001 -o backup.tar

# Archive each input separately, keeping macOS metadata
bld compress -f zip --separate --keep-mac ./dirA ./dirB

# List, test, and selectively extract
bld list out.zip --json
bld test out.zip --password-stdin
bld extract out.zip -o ./out --select src/main.blood --password-stdin

# Safe Trash (only trashes originals after verified exit 0)
bld compress -f tar.gz --verify --trash -o notes.tar.gz ./notes
```

Exit codes match `bld.core.EXIT_*`: `0` OK · `1` general · `2` usage · `3` I/O · `4` missing tool · `5` unsupported option · `6` verify failed · `7` crypto error · `8` unsafe path (Zip Slip) · `9` Trash failed · `10` partial batch · `130` cancelled.

---

## Architecture

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                              User Surfaces                              │
│   CLI: dist/bld (src/cli.blood)      GUI: dist/bld.app (src/gui.blood)  │
│   • Flags, TTY progress, --json      • Compact Compress + Browse Drawer │
│   • Scriptable exit codes 0..10,130  • AppKit + Metal (bld_shaders.metal)│
└───────────────────────────────┬─────────────────────────────────────────┘
                                │
┌───────────────────────────────▼─────────────────────────────────────────┐
│                  Pure Blood Core (src/core.blood, caps: [])             │
│   Zero unsafe · Zero FFI · Format capability matrix · 6-stop slider map │
│   Fail-closed job validator · Extension detector · Path sanitizer       │
│   Byte-size parser/formatter · Trash safety state machine · NDJSON      │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │  Blood C-FFI (src/ffi.blood)
┌───────────────────────────────▼─────────────────────────────────────────┐
│                Thin C ABI Shim (native/bld_shim.h, v1)                  │
│   native/shim_archive.c                    native/shim_platform.c       │
│   • System libarchive.2.dylib (3.7.4)      • Zero-shell posix_spawn     │
│     via minimal extern prototypes          • Stdin/0600-tmpfile secrets │
│     (no Homebrew headers required)         • Runtime tool probe         │
│   • SDK libcompression raw streams         • 256 KB byte-split / rejoin │
│   • 256 KB streaming + cancel/progress     • lstat + /usr/bin/trash     │
│   • O_NOFOLLOW + Zip Slip guard            • Scrubbed diagnostics ring  │
└─────────────────────────────────────────────────────────────────────────┘
```

### Design Decisions & Blood `0.0.22` Notes

- **Pinned toolchain:** `blood 0.0.22 (#609f4152, store vintage #97d9c993)` — SHA-256 verified install.
- **No Homebrew `archive.h` dependency:** macOS 27.3 SDK ships `libarchive.2.tbd` but omits `archive.h` / `archive_entry.h`; `native/shim_archive.c` declares minimal ABI-compatible `extern` prototypes verified against runtime `libarchive 3.7.4`.
- **Re-sign after `strip` on macOS arm64:** `strip` invalidates the linker's ad-hoc signature and causes exit code `137` (`SIGKILL`). `build.sh` always runs `codesign --force --sign -` immediately after `strip`.
- **Pure core separation:** Following `anomalyco/bpack`'s idiom, `src/core.blood` runs with `caps: []` and zero FFI so `blood test` exercises all validation, formatting, path-safety, and Trash logic deterministically.

---

## Running Tests

```sh
# Pure Blood core unit tests (isolated caps: [] package; root package.blood builds CLI)
TMP_CORE="$(mktemp -d)" && mkdir -p "$TMP_CORE/src" \
  && cp src/core.blood tests/core_test.blood "$TMP_CORE/src/" \
  && printf 'Package {\n    name: "bld_core_test"\n    src: "src"\n    caps: []\n    test_caps: []\n    deps: []\n}\n' > "$TMP_CORE/package.blood" \
  && (cd "$TMP_CORE" && blood test && blood test --engine vm) \
  && rm -rf "$TMP_CORE"

# End-to-end CLI, interop, encryption, UTF-8, empty streams, Zip Slip, metadata, split, Trash & linkage suite
./tests/run_tests.sh
```

---

## Finder Integration

`macos/Info.plist` registers `bld.app` at `LSHandlerRank: Alternate` (never hijacks Archive Utility unless you choose *Always Open With* in Finder) for:
- **System UTIs:** `.zip`, `.zipx`, `.tar`, `.gz`, `.tgz`, `.tar.gz`, `.bz2`, `.tbz`, `.tbz2`, `.tar.bz2`, `.aar`, `.aea`, `.dmg`, `.iso`, `.xar`
- **Imported UTIs:** `.xz`, `.txz`, `.tar.xz`, `.7z`, `.zst`, `.zstd`, `.tzst`, `.br`, `.tbr`, `.lz4`, `.lz`, `.tlz`, `.rar`
- **Dock drop:** Dropping a supported archive opens the **Browse drawer** immediately; dropping regular files/folders stages them in the **Compress view** (`⌃⇧Z`, `⌃⇧T`, `⌃⇧G`, `⌃⇧B`, `⌃⇧X`, `⌃⇧A`, `⌃⇧D`, `⌃⇧R`, `⌃⇧7`, `⌃⇧S`).

---

## Credits

- **[anomalyco/blood](https://github.com/anomalyco/blood)** — Blood programming language, compiler (`v0.0.22`), and `bpack` pure-core packaging idiom.
- **[cyriltovena/leech](https://github.com/cyriltovena/leech)** — MIT-licensed macOS Blood app whose obsidian/crimson palette, hybrid Metal shader fallback, and `lstat`-guarded Trash pattern inspired `bld`'s visual language (no proprietary icons or verbatim shader code copied).
- **[Keka](https://www.keka.io/)** — Reference for the compact macOS compression panel layout, slider stops, and `⌃⇧` format shortcuts.

## License

[MIT](LICENSE) © 2026 Swapnil
