# bld Phase 0 Toolchain & Capability Report

* **Date:** 2026-12-25
* **Host:** macOS `27.3` (Build `26C62`), `arm64`
* **Xcode / Compiler:** `/Applications/Xcode.app/Contents/Developer`, Apple clang `21.0.0` (`clang-2100.5.3.3`), target `arm64-apple-darwin27.3.0`
* **Repo State:** Git initialized on branch `main` at `/Users/swap/Developer/bld`. `.gitignore` keeps `ss` ignored plus `build/`, `dist/`, `*.app`, `*.dSYM`, `.blood/`, `*.o`, `*.a`, `*.dylib`, `tmp/`, `fixtures-tmp/`, `/tmp/`, `.DS_Store`.

---

## 1. Blood Toolchain Install & Pin

* **Version installed:** `blood 0.0.22 (#609f4152, store vintage #97d9c993)` (latest GitHub release `v0.0.22`, published `2026-12-24T05:33:25Z`).
* **Installer:** Official `tools/install/install.sh --version 0.0.22` (SHA-256 verified fail-closed against `SHA256SUMS.txt`).
* **Archive SHA-256 (`blood-0.0.22-macos-arm64.tar.gz`):** `c25990eff1787df0a1be04a66173f5f46c32d0c9c90766ec3b28a70d6f17d5c4`
* **Install path:** `/Users/swap/.blood/bin/blood` (symlink to `../default/blood` -> `toolchains/v0.0.22`).
* **PATH note:** Add `export PATH="$HOME/.blood/bin:$PATH"` in build scripts / shells.
* **Built-in reference:** `blood guide list` provides 15 offline topics (`overview`, `std`, `language`, `ownership`, `effects`, `bytes`, `packages`, `concurrency`, `testing`, `ui`, `perf`, `ffi`, `style`, `naming`, `traps`).
* **Reference checkout:** Cloned `v0.0.22` into `/tmp/blood-ref` (not committed). Note: `blood` already ships `pkg/objc`, `pkg/ui/desktop`, `pkg/tar`, `pkg/zip`, and `std.sys.process`.
* **Breaking notes in `v0.0.22` (`UPGRADE.md`):**
  * Cross-package `priv` struct field reads are rejected (`sealed_field_read`).
  * `std.sys.Stat` adds `nlink: u64 = 0`.
  * `CACHE_FORMAT` is `34`, `SIG_HASH_DOMAIN` is `b2.sig.v16`.
  * Pre-alpha: no backward-compatibility guarantees before 1.0; crypto/TLS packages remain unaudited.

### Relevant `blood build` Flags
```text
blood build [ENTRY] [-o OUT] [--dev | --release]
  [--emit exe|dylib|cdylib|staticlib|ir]
  [--opt 0|1|2|3|s|z]
  [--lto off|thin|full]
  [--pgo off|generate[=DIR]|use=PATH]
  [--asan | --tsan | --ubsan]
  [--symbols] [--emit-header PATH] [--rt-prefix NAME] [--state-type TYPE]
  [--target TRIPLE]
```

---

## 2. Spike Results & Measured Native Binary Sizes

All spikes were built in `/tmp/bld-spike` (outside the repo), stripped with `strip`, and re-signed with `codesign --force --sign -` (required on macOS arm64 after `strip`).

| Spike | Build Flags | Unstripped (bytes) | `strip` (bytes) | `strip` + `codesign -` (bytes) | Verified Output |
| :--- | :--- | ---: | ---: | ---: | :--- |
| `hello` (pure Blood `Stdio`) | `--release` | 135,702 | 135,718 | — | — |
| `hello` (pure Blood `Stdio`) | `--release --opt z --lto full` | 84,996 | 84,996 | **84,672** (~82.7 KB) | `hello from bld spike` |
| `arch` (Blood + C shim + system `libarchive.2.dylib`) | `--release` | 171,045 | 170,933 | — | — |
| `arch` (Blood + C shim + system `libarchive.2.dylib`) | `--release --opt z --lto full` | 103,827 | 103,715 | **103,264** (~100.8 KB) | `rc=0 count=1 extracted_len=18` |
| `metal` (Blood + ObjC ARC + AppKit/Metal) | `--release` | 169,574 | 169,558 | — | — |
| `metal` (Blood + ObjC ARC + AppKit/Metal) | `--release --opt z --lto full` | 102,292 | 102,276 | **101,856** (~99.5 KB) | `metal_device_name_len=8` |

> **Important macOS arm64 signing note:** `strip` invalidates the linker's ad-hoc signature and causes exit code `137` (`SIGKILL`) on launch. Always run `codesign --force --sign - <binary>` immediately after `strip`.

> **Symbol count note:** `blood build --release --opt z --lto full` already produces nearly stripped binaries (`nm` showed 68 symbols before `strip`, 64 after for `arch_z`).

### `otool -L` Outputs
**`hello_z_strip`:**
* `/usr/lib/libSystem.B.dylib` (compat `1.0.0`, current `1359.40.3`)

**`arch_z_strip`:**
* `/usr/lib/libarchive.2.dylib` (compat `9.0.0`, current `9.2.0`)
* `/usr/lib/libSystem.B.dylib` (compat `1.0.0`, current `1359.40.3`)
*(Zero Homebrew runtime dependencies.)*

**`metal_z_strip`:**
* `/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit` (compat `45.0.0`, current `2775.30.113`)
* `/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation` (compat `300.0.0`, current `5027.2.9`)
* `/System/Library/Frameworks/Metal.framework/Versions/A/Metal` (compat `1.0.0`, current `384.7.0`)
* `/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore` (compat `1.2.0`, current `1223.20.11`)
* `/usr/lib/libSystem.B.dylib` (compat `1.0.0`, current `1359.40.3`)
* `/usr/lib/libobjc.A.dylib` (compat `1.0.0`, current `228.0.0`)

---

## 3. Working Blood C-FFI & ObjC/Metal Pattern

### Verdict: **FFI is fully viable and clean.**
Blood supports native C and Objective-C (`.m`, `-fobjc-arc`) compilation and linking directly inside `package.blood` via `ffi: Ffi { symbols: [...], common: Link { ... }, macos: Link { ... } }`.

### Gotchas Discovered During Spike
1. **`std.sys.Host` requires `.Net` (and `.Process`, `.Env`, `.Fs`).** For minimal binaries, declare only the caps actually used (e.g., `caps: [.Stdio]` with `needs { std.sys.Stdio }`).
2. **`try { ... } catch` only catches failures raised with `?` or `fail`.** Calling a failing function like `std.sys.Stdio.write_out(out)` inside `try` requires `?`: `write_out(out)?`.
3. **macOS 27.3 SDK omits `archive.h` and `archive_entry.h`.** Only `libarchive.2.tbd` (and `libarchive.tbd`) are shipped under `$(xcrun --show-sdk-path)/usr/lib/`. The C shim can declare minimal ABI-compatible `extern` prototypes directly (verified against Homebrew `libarchive 3.8.11` headers and runtime-tested against system `/usr/lib/libarchive.2.dylib`), eliminating any Homebrew build-time or runtime dependency.
4. **Slice passing:** `[u8]` lowers to `(const uint8_t *ptr, size_t len)` in C. `std.ffi.CStr` lowers to `const char *` (static literals use `c"..."`).

### Working `package.blood` (Blood + `libarchive` C Shim)
```blood
Package {
    name: "archspike"
    src: "."
    caps: [.Stdio]
    test_caps: []
    deps: []
    ffi: Ffi {
        symbols: ["bld_archive_*"]
        common: Link {
            include_dirs: ["."]
        }
        macos: Link {
            c_sources: ["shim_archive.c"]
            c_flags: ["-std=c11", "-Wall", "-Wextra"]
            libs: ["archive"]
        }
    }
}
```

### Working `package.blood` (Blood + ObjC/AppKit/Metal Shim)
```blood
Package {
    name: "metalspike"
    src: "."
    caps: [.Stdio]
    test_caps: []
    deps: []
    ffi: Ffi {
        symbols: ["bld_metal_probe"]
        macos: Link {
            c_sources: ["shim_metal.m"]
            c_flags: ["-fobjc-arc", "-Wall", "-Wextra"]
            frameworks: ["AppKit", "Foundation", "Metal", "QuartzCore"]
        }
    }
}
```

### Working `main.blood` (Blood ↔ C Shim)
```blood
namespace archspike

extern service ArchiveShim {
    fn roundtrip_tgz(archive_path: std.ffi.CStr, entry_name: std.ffi.CStr, data: [u8]) -> i32 = "bld_archive_roundtrip_tgz";
    fn list_count(archive_path: std.ffi.CStr) -> i32 = "bld_archive_list_count";
    fn extract_first_len(archive_path: std.ffi.CStr) -> i32 = "bld_archive_extract_first_len";
}

pub fn main() needs { std.sys.Stdio } {
    provide { ArchiveShim } {
        let rc = ArchiveShim.roundtrip_tgz(c"/tmp/bld-spike/test.tar.gz", c"hello.txt", "hello bld archive\n")
        let cnt = ArchiveShim.list_count(c"/tmp/bld-spike/test.tar.gz")
        let elen = ArchiveShim.extract_first_len(c"/tmp/bld-spike/test.tar.gz")
        let out = "rc=${rc} count=${cnt} extracted_len=${elen}\n"
        let _ = try { std.sys.Stdio.write_out(out)? } catch {
            std.sys.IoError { .. } => ()
        }
    }
}
```

### Minimal Working `shim_archive.c` (Zero Homebrew Headers)
```c
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <sys/stat.h>

struct archive;
struct archive_entry;

#define ARCHIVE_OK 0

extern struct archive *archive_write_new(void);
extern int archive_write_set_format_pax_restricted(struct archive *);
extern int archive_write_add_filter_gzip(struct archive *);
extern int archive_write_open_filename(struct archive *, const char *filename);
extern int archive_write_header(struct archive *, struct archive_entry *);
extern ssize_t archive_write_data(struct archive *, const void *, size_t);
extern int archive_write_close(struct archive *);
extern int archive_write_free(struct archive *);
extern struct archive_entry *archive_entry_new(void);
extern void archive_entry_free(struct archive_entry *);
extern void archive_entry_set_pathname(struct archive_entry *, const char *);
extern void archive_entry_set_size(struct archive_entry *, int64_t);
extern void archive_entry_set_filetype(struct archive_entry *, unsigned int);
extern void archive_entry_set_perm(struct archive_entry *, mode_t);
extern const char *archive_entry_pathname(struct archive_entry *);
extern struct archive *archive_read_new(void);
extern int archive_read_support_filter_all(struct archive *);
extern int archive_read_support_format_all(struct archive *);
extern int archive_read_open_filename(struct archive *, const char *filename, size_t block_size);
extern int archive_read_next_header(struct archive *, struct archive_entry **);
extern ssize_t archive_read_data(struct archive *, void *, size_t);
extern int archive_read_free(struct archive *);
```
Verified created archive with `/usr/bin/tar -tzvf` and `/usr/bin/tar -xOzf` (`-rw-r--r-- 0 0 0 18 hello.txt`, payload `hello bld archive\n`).

### Build Command Recipe (Release Smallest Binary)
```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build <pkg>.main --release --opt z --lto full -o build/<bin>
strip build/<bin>
codesign --force --sign - build/<bin>
```

---

## 4. macOS 27.3 `libarchive.2.dylib` Capability Matrix (Measured at Runtime)

* **System library:** `/usr/lib/libarchive.2.dylib` (`libarchive 3.7.4`, details: `zlib/1.2.12 liblzma/5.4.3 bz2lib/1.0.8`).
* **SDK presence:** `usr/lib/libarchive.2.tbd` and `libarchive.tbd` present; `usr/include/archive.h` and `archive_entry.h` **absent**.
* **Comparison — Homebrew keg-only `libarchive`:** `3.8.11` at `/opt/homebrew/opt/libarchive` (`zlib/1.2.12 liblzma/5.8.5 bz2lib/1.0.8 liblz4/1.11.1 libzstd/1.6.0 expat/expat_2.7.4 CommonCrypto/system libb2/system`). Has headers and built-in `zstd` + `lz4` + `CommonCrypto`.

### Filters (System `libarchive 3.7.4`)

| Filter | Read (`rc`) | Write (`rc`) | Native or External? |
| :--- | :--- | :--- | :--- |
| `gzip` | `0` (OK) | `0` (OK) | Built-in (`zlib/1.2.12`) |
| `bzip2` | `0` (OK) | `0` (OK) | Built-in (`bz2lib/1.0.8`) |
| `xz` | `0` (OK) | `0` (OK) | Built-in (`liblzma/5.4.3`) |
| `lzma` | `0` (OK) | `0` (OK) | Built-in (`liblzma/5.4.3`) |
| `lzip` | `0` (OK) | `0` (OK) | Built-in |
| `lz4` | `-20` (WARN) | `-20` (WARN) | **External `lz4` CLI** (`Using external lz4 program`) |
| `zstd` | `-20` (WARN) | `-20` (WARN) | **External `zstd` CLI** (`Using external zstd program`) |
| `lrzip` | `-20` (WARN) | `-20` (WARN) | **External `lrzip` CLI** |
| `lzop` | `-20` (WARN) | — | **External `lzop` CLI** |

Verified with `PATH=/usr/bin:/bin /usr/bin/tar --zstd` and `--lz4`: both fail with `rc=1` (`Can't launch external program`). They succeed only when Homebrew binaries are on `PATH`.

### Formats & Encryption (System `libarchive 3.7.4`)

| Format | Read | Write | Roundtrip Verified | Encryption Notes |
| :--- | :--- | :--- | :--- | :--- |
| `tar` (`pax_restricted`) | Yes (`rc=0`) | Yes (`rc=0`) | Yes (`.tar.gz`, `.tar.bz2`, `.tar.xz`) | No native encryption |
| `zip` | Yes (`rc=0`) | Yes (`rc=0`) | Yes (146 B wrote, 12 B read) | **WinZip AE-2 AES-256 WORKS natively!** Verified below. |
| `7zip` | Yes (`rc=0`) | Yes (`rc=0`) | Yes (`lzma2` OK) | **WARNING: `archive_write_set_passphrase` is silently ignored (`enc=0`)!** Do NOT use `libarchive` for encrypted `.7z`. |
| `rar` / `rar5` | Yes (`rc=0`) | No | Symbol/init OK (no fixture tested) | Read-only format support initialized cleanly |
| `iso9660` | Yes (`rc=0`) | Yes (`rc=0`) | Yes (`364K` file written via `open_filename`) | Needs >64 KB buffer (fails with `Buffer exhausted` on 64 KB memory buffer) |
| `cab` | Yes (`rc=0`) | No | Init OK | Read-only |
| `xar` | Yes (`rc=0`) | Yes (`rc=0`) | Init OK | Note: Homebrew `libarchive 3.8.11` returned `-20` (`Xar not supported on this platform`) |

### Crucial Finding: System `libarchive 3.7.4` Writes Real WinZip AE-2 AES-256 `.zip`
Contrary to older macOS assumptions, calling:
```c
archive_write_set_format_zip(a);
archive_write_set_format_option(a, "zip", "encryption", "aes256");
archive_write_set_passphrase(a, pw);
```
on macOS 27.3 `/usr/lib/libarchive.2.dylib` **succeeds and produces valid WinZip AE-2 AES-256 output**:
* Extra field `0x9901` present in both local and central directory headers (`0199070002004145030800`: version `AE-2`, vendor `AE`, strength `3` = AES-256, compression method `8` = deflate).
* `python3 zipfile` confirms `compress_type: 99`, `flag_bits: 0x9`.
* Reading back with **wrong** password fails: `next_hdr=0 read_data=-25 err=Incorrect passphrase`.
* Reading back with **right** password succeeds: `read_data=12`, `is_data_enc=1`, `is_meta_enc=0` (filenames remain unencrypted per WinZip AE-2 spec).
* Note: stock `/usr/bin/unzip` (`UnZip 6.00`) prints `Unk:099` (Info-ZIP 6.00 lacks AES support — expected). `7zz`, Keka, WinRAR, and `libarchive` read AE-2.
* Option `"zipcrypto"` is rejected (`zip: unknown encryption 'zipcrypto'`); `"traditional"` writes weak PKZip 2.0 encryption (do **not** expose as AES-256).

---

## 5. macOS 27.3 SDK `libcompression` & System CLI Tools

### `libcompression` (`$(xcrun --show-sdk-path)/usr/include/compression.h` + `libcompression.tbd`)
Present in SDK. Algorithms exposed:
* `COMPRESSION_LZ4` (`0x100`), `COMPRESSION_LZ4_RAW` (`0x101`)
* `COMPRESSION_ZLIB` (`0x205`)
* `COMPRESSION_LZMA` (`0x306`)
* `COMPRESSION_LZFSE` (`0x801`)
* `COMPRESSION_BROTLI` (`0xB02`, macOS 12.0+)
* `COMPRESSION_LZBITMAP` (`0x702`, buffer API only, macOS 12.0+)
* `COMPRESSION_LZRAVEN` (`0xD05`, buffer API only, macOS 27.0+)
* `COMPRESSION_LZMESH` (`0xE05`, buffer API only, macOS 27.0+)

### System Archive Binaries

| Tool | Version / Size | Key Flags & Verified Behavior |
| :--- | :--- | :--- |
| `/usr/bin/tar` | `bsdtar 3.5.3` (`libarchive 3.7.4`, `zlib/1.2.12`, `liblzma/5.4.3`, `bz2lib/1.0.8`) | `-z/-j/-J/--lzma`; `--no-mac-metadata` / `--mac-metadata`. `--zstd` and `--lz4` shell out to external binaries (fail under stock `PATH=/usr/bin:/bin`). Does NOT support `--options zip:encryption=aes256` (`Unknown module name: 'zip'`). |
| `/usr/bin/aa` | 527 KB (AppleArchive) | Commands: `archive`, `extract`, `list`, `convert`, `manifest`, `verify`, `check-and-fix`, `append`, `patch`. Algos: `lzfse` (default 4m), `lzma`, `lzraven`, `zlib`, `lz4`, `lzbitmap`, `raw`. Metadata exclusion: `-exclude-field xat,acl`, `-exclude-name .DS_Store`. Encryption: `-password <file>`, `-key <file>`, `-recipient-pub`, `-keychain`. Verified `aa archive -password <file>` succeeds (`rc=0`). |
| `/usr/bin/aea` | 337 KB (Apple Encrypted Archive) | Commands: `encrypt`, `decrypt`, `append`, `sign`, `id`, `remove-from-keychain`. Profiles `0..5` (default password mode `5: hkdf_sha256_aesctr_hmac__scrypt__none`). **GOTCHA: `-profile 5` rejects passwords <= 16 chars** (`Error 0xb9076000: Password is too short`; 16 rejected, 20 accepted). Use `-password <file>` (never `-password-value` on argv). Algos: `lzfse`, `lzma`, `lzraven`, `zlib`, `lz4`, `lzbitmap`, `none`. |
| `/usr/sbin/diskutil` | Replacement for deprecated `hdiutil` verbs | On macOS 27.3, `hdiutil attach`, `detach`, and `create` print deprecation warnings pointing to `diskutil image create/attach` and `diskutil eject`. `diskutil image create [--encrypt] [--stdinpassphrase] [--plist] from [--format ASIF\|RAW\|UDRO\|UDSB\|UDZO\|ULFO\|ULMO] [--volumeName <name>] <src> <dst>`. |
| `/usr/bin/hdiutil` | 763 KB | Still present (`create -encryption AES-256 -stdinpass -format UDZO\|ULFO\|ULMO\|UDRO`, `verify`, `checksum`, `imageinfo`, `isencrypted`), but `create`/`attach`/`detach` emit deprecation warnings. |
| `/usr/bin/ditto` | 270 KB | PKZip: `-c -k [--keepParent]`. Mac metadata exclusion: `--norsrc --noextattr --noqtn --noacl` (or `DITTONORSRC=1`). `--sequesterRsrc` adds `__MACOSX`. `--zlibCompressionLevel <num>`. `--password` is read-only prompt. Verified `ditto --norsrc --noextattr --noqtn --noacl -c -k` works (`rc=0`). |
| `/usr/bin/zip` | Info-ZIP `Zip 3.0` (Apple build) | Native split volumes `-s ssize` (`.z01`/`.zip`). `-T` verify, `-X` exclude extra attrs, `-y` preserve symlinks, `-0`..`-9`. **Weak PKZip 2.0 encryption only (`-e` / `-P`); NO AES-256.** |
| `/usr/bin/unzip` | Info-ZIP `UnZip 6.00` (Apple build) | Supports Zip64, symlinks, weak PKZip 2.0 decryption. **Cannot decrypt WinZip AE-2 AES-256 (`Unk:099`).** |

---

## 6. Optional Homebrew Tools Found on This Mac

| Tool | Status | Path & Version | Key Flags Noted |
| :--- | :--- | :--- | :--- |
| `7zz` | **Not installed** | — | Recommend `brew install sevenzip` for `.7z` encrypted read/write and fast browsing |
| `7z` | **Not installed** | — | — |
| `unrar` | **Not installed** | — | Proprietary; `libarchive` has `rar`/`rar5` read init |
| `lzip` | **Not installed** | — | Built into system `libarchive 3.7.4` |
| `zstd` | Installed | `/opt/homebrew/bin/zstd` (`v1.6.0`) | `--ultra` (up to 22), `--long[=#]`, `-T#` (0=auto) |
| `brotli` | Installed | `/opt/homebrew/bin/brotli` (`1.2.1`) | `-q 0..11`, `-Z`/`--best` (11), `-f`, `-d` |
| `lz4` | Installed | `/opt/homebrew/bin/lz4` (`v1.11.1`) | `-1`..`-12`, `-T#`, `-B4`..`-B7`, `-BI`/`-BD`, `-BX` |
| `xz` | Installed | `/opt/homebrew/bin/xz` (`5.8.5`) | `-0`..`-9`, `-e`/`--extreme`, `-T#` |
| `libarchive` (keg-only) | Installed | `/opt/homebrew/opt/libarchive` (`3.8.11`) | Not linked into `/opt/homebrew/lib` by default; provides headers + native `zstd`/`lz4`/`b2`/`CommonCrypto` |

---

## 7. Actionable Implications for `bld` Builders

1. **Zero-dependency core works out of the box:** Linking `/usr/lib/libarchive.2.dylib` via minimal C prototypes produces a **~101 KB** stripped+signed arm64 binary with zero Homebrew runtime dependencies.
2. **AES-256 `.zip` does NOT require `7zz` on macOS 27.3:** System `libarchive 3.7.4` natively writes and reads valid WinZip AE-2 AES-256 `.zip` files (`0x9901` extra field, strength `3`). Do not expose `traditional` ZipCrypto under AES-256, and warn users that stock `/usr/bin/unzip 6.00` cannot extract AE-2 archives.
3. **Never use `libarchive` for encrypted `.7z`:** `archive_write_set_passphrase` is silently ignored (`enc=0`). Require `7zz` (or fail closed) for encrypted `.7z`.
4. **Gate `zstd`/`lz4`/`lrzip` on explicit binary detection:** System `libarchive` falls back to shelling out for them (`rc=-20`) and fails if not on `PATH` (GUI apps launched from Finder do not inherit Homebrew `PATH`). Either invoke detected `/opt/homebrew/bin/{zstd,lz4}` directly via `posix_spawn` or use `libcompression` for raw `lz4`/`brotli`/`lzfse`/`lzma`/`zlib`/`lzraven`/`lzbitmap` streams.
5. **Handle `/usr/bin/aea` password length explicitly:** Profile 5 (`scrypt`) rejects passwords <= 16 characters; surface a clear validation message in CLI/GUI before invoking `aea`, and always pass passwords via temporary mode-`0600` file or pipe — never argv.
6. **Prefer `/usr/sbin/diskutil image create` for `.dmg`:** Avoids macOS 27.3 `hdiutil` deprecation warnings and supports `--encrypt --stdinpassphrase --plist`.
7. **Always `codesign --force --sign -` after `strip`:** Required for arm64 execution; skipping causes `SIGKILL` (`137`).
8. **Blood `std.sys.process` exists:** Check `/tmp/blood-ref/std/sys/process.blood` before writing a custom `posix_spawn` C wrapper, or keep a thin `shim_process.c` if pipe/fd/cancel semantics require it.
