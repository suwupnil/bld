#!/usr/bin/env bash
# End-to-end automated test suite for `dist/bld`.
# Exercises real archives, cross-tool interop, WinZip AES-256, encrypted 7z fail-closed,
# AEA password length validation, Zip Slip rejection, macOS metadata exclusion,
# split/rejoin bit-exactness, Trash safety, --separate, --select, and otool -L / sizes.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BLD="${1:-${BLD:-$REPO_ROOT/dist/bld}}"
APP_BIN="${APP_BIN:-$REPO_ROOT/dist/bld.app/Contents/MacOS/bld}"

if [[ ! -x "$BLD" ]]; then
    echo "ERROR: executable not found: $BLD" >&2
    echo "Build first with ./build.sh (or pass path as first argument)." >&2
    exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/bld-e2e.XXXXXX")"
ABS_ESCAPE_TARGET="/tmp/bld-zipslip-abs-$$.txt"

cleanup() {
    rm -rf "$WORK"
    rm -f "$ABS_ESCAPE_TARGET"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0

# ANSI colors only when stdout is a TTY and NO_COLOR is unset
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_GREEN=$'\033[32m'
    C_RED=$'\033[31m'
    C_YELLOW=$'\033[33m'
    C_CYAN=$'\033[36m'
    C_DIM=$'\033[2m'
    C_RESET=$'\033[0m'
else
    C_GREEN="" C_RED="" C_YELLOW="" C_CYAN="" C_DIM="" C_RESET=""
fi

section() { printf "\n%s=== %s ===%s\n" "$C_CYAN" "$1" "$C_RESET"; }
pass()    { PASS_COUNT=$((PASS_COUNT + 1)); printf "  %s[PASS]%s %s\n" "$C_GREEN" "$C_RESET" "$1"; }
fail()    { FAIL_COUNT=$((FAIL_COUNT + 1)); printf "  %s[FAIL]%s %s\n" "$C_RED" "$C_RESET" "$1"; }
skip()    { SKIP_COUNT=$((SKIP_COUNT + 1)); printf "  %s[SKIP]%s %s\n" "$C_YELLOW" "$C_RESET" "$1"; }
note()    { printf "  %s[INFO]%s %s\n" "$C_DIM" "$C_RESET" "$1"; }

sha256_file() {
    shasum -a 256 "$1" | awk '{print $1}'
}

find_extracted_file() {
    local root="$1"
    local name="$2"
    find "$root" -type f -name "$name" | head -n 1
}

# Parse JSON or NDJSON stream in python3 helper
py_has_tool() {
    command -v "$1" >/dev/null 2>&1 || [[ -x "/opt/homebrew/bin/$1" ]] || [[ -x "/usr/local/bin/$1" ]]
}

# Detect optional tools up front (matching shim_platform.c search paths)
HAS_7ZZ=0;  py_has_tool 7zz  && HAS_7ZZ=1
HAS_ZSTD=0; py_has_tool zstd && HAS_ZSTD=1
HAS_BROTLI=0; py_has_tool brotli && HAS_BROTLI=1

# Prepare shared deterministic fixtures
FIX_DIR="$WORK/fixture"
mkdir -p "$FIX_DIR/sub"
printf 'Hello bld end-to-end test!\nLine 2 with digits: 0123456789\n' > "$FIX_DIR/hello.txt"
printf 'Nested file payload for archive round-trip.\n' > "$FIX_DIR/sub/nested.txt"
SINGLE_FILE="$WORK/single.txt"
printf 'Single stream compression payload: %s\n' "$(python3 -c 'print("bld-stream-" * 200)')" > "$SINGLE_FILE"
SINGLE_SHA="$(sha256_file "$SINGLE_FILE")"
HELLO_SHA="$(sha256_file "$FIX_DIR/hello.txt")"
NESTED_SHA="$(sha256_file "$FIX_DIR/sub/nested.txt")"

note "Testing binary: $BLD"
note "Scratch dir:    $WORK"

# ============================================================================
# 1. --version & formats --json
# ============================================================================
section "1. Version & formats --json"

VER_OUT="$("$BLD" --version 2>&1)"
VER_RC=$?
if [[ $VER_RC -eq 0 && -n "$VER_OUT" && "$VER_OUT" == *"bld"* ]]; then
    pass "bld --version exited 0 ($VER_OUT)"
else
    fail "bld --version failed (rc=$VER_RC, out='$VER_OUT')"
fi

FMT_JSON="$WORK/formats.json"
"$BLD" formats --json > "$FMT_JSON" 2>"$WORK/formats.err"
FMT_RC=$?
if [[ $FMT_RC -ne 0 ]]; then
    fail "bld formats --json exited $FMT_RC (stderr: $(cat "$WORK/formats.err"))"
else
    CHECK_OUT="$(python3 - "$FMT_JSON" "$HAS_ZSTD" "$HAS_7ZZ" <<'PY'
import json, sys

path = sys.argv[1]
has_zstd = sys.argv[2] == "1"
has_7zz = sys.argv[3] == "1"

raw = open(path, "r", encoding="utf-8").read().strip()
if not raw:
    print("EMPTY")
    sys.exit(1)

# Accept either a single JSON document or NDJSON lines
objs = []
try:
    parsed = json.loads(raw)
    objs = parsed if isinstance(parsed, list) else [parsed]
except json.JSONDecodeError:
    for line in raw.splitlines():
        line = line.strip()
        if not line:
            continue
        objs.append(json.loads(line))

# Extract format records from common shapes: list of formats, {"formats": [...]}, or NDJSON events
records = {}
for obj in objs:
    if isinstance(obj, dict) and isinstance(obj.get("formats"), list):
        for item in obj["formats"]:
            if isinstance(item, dict) and "name" in item:
                records[item["name"]] = item
    elif isinstance(obj, dict) and "name" in obj:
        records[obj["name"]] = obj

required = {"zip", "tar", "tar.gz", "tar.bz2", "tar.xz", "gz", "bz2", "xz", "aar", "aea"}
missing = sorted(required - set(records.keys()))
if missing:
    print(f"MISSING_FORMATS:{missing}")
    sys.exit(1)

# Verify core availability
for name in ("zip", "tar", "tar.gz"):
    rec = records[name]
    if "available" in rec and not rec["available"]:
        print(f"CORE_UNAVAILABLE:{name}")
        sys.exit(1)

# Verify live optional tool probe accuracy if field present
if "zstd" in records and "available" in records["zstd"]:
    if bool(records["zstd"]["available"]) != has_zstd:
        print(f"ZSTD_PROBE_MISMATCH:reported={records['zstd']['available']},actual={has_zstd}")
        sys.exit(1)
if "tar.zst" in records and "available" in records["tar.zst"]:
    if bool(records["tar.zst"]["available"]) != has_zstd:
        print(f"TAR_ZST_PROBE_MISMATCH:reported={records['tar.zst']['available']},actual={has_zstd}")
        sys.exit(1)

print(f"OK:{len(records)}")
PY
)"
    PY_RC=$?
    if [[ $PY_RC -eq 0 ]]; then
        pass "bld formats --json valid & probe accurate ($CHECK_OUT)"
    else
        fail "bld formats --json validation failed: $CHECK_OUT"
    fi
fi

# ============================================================================
# 2. Round-trip compress / list / test / extract
# ============================================================================
section "2. Core & optional format round-trips"

rt_archive() {
    local fmt="$1"
    local ext="$2"
    local optional="${3:-0}"
    local arch="$WORK/rt_${fmt//./_}.${ext}"
    local outdir="$WORK/ext_${fmt//./_}"
    mkdir -p "$outdir"

    if ! "$BLD" compress -f "$fmt" -o "$arch" "$FIX_DIR" >"$WORK/c_${fmt}.log" 2>&1; then
        if [[ "$optional" == "1" ]]; then
            skip "$fmt compress unavailable ($(tail -n 1 "$WORK/c_${fmt}.log"))"
        else
            fail "$fmt compress failed: $(cat "$WORK/c_${fmt}.log")"
        fi
        return
    fi

    if [[ ! -s "$arch" ]]; then
        fail "$fmt produced empty or missing archive $arch"
        return
    fi

    if ! "$BLD" list "$arch" >"$WORK/l_${fmt}.log" 2>&1; then
        fail "$fmt list failed: $(cat "$WORK/l_${fmt}.log")"
        return
    fi

    if ! "$BLD" test "$arch" >"$WORK/t_${fmt}.log" 2>&1; then
        fail "$fmt test failed: $(cat "$WORK/t_${fmt}.log")"
        return
    fi

    if ! "$BLD" extract "$arch" -o "$outdir" >"$WORK/x_${fmt}.log" 2>&1; then
        fail "$fmt extract failed: $(cat "$WORK/x_${fmt}.log")"
        return
    fi

    local got_hello got_nested
    got_hello="$(find_extracted_file "$outdir" "hello.txt")"
    got_nested="$(find_extracted_file "$outdir" "nested.txt")"
    if [[ -n "$got_hello" && -n "$got_nested" && "$(sha256_file "$got_hello")" == "$HELLO_SHA" && "$(sha256_file "$got_nested")" == "$NESTED_SHA" ]]; then
        pass "$fmt round-trip (compress/list/test/extract, SHA-256 match)"
    else
        fail "$fmt round-trip content mismatch (hello='$got_hello', nested='$got_nested')"
    fi
}

rt_stream() {
    local fmt="$1"
    local ext="$2"
    local optional="${3:-0}"
    local arch="$WORK/rts_${fmt}.${ext}"
    local out_file="$WORK/ext_stream_${fmt}.txt"

    if ! "$BLD" compress -f "$fmt" -o "$arch" "$SINGLE_FILE" >"$WORK/cs_${fmt}.log" 2>&1; then
        if [[ "$optional" == "1" ]]; then
            skip "$fmt stream compress unavailable ($(tail -n 1 "$WORK/cs_${fmt}.log"))"
        else
            fail "$fmt stream compress failed: $(cat "$WORK/cs_${fmt}.log")"
        fi
        return
    fi

    if [[ ! -s "$arch" ]]; then
        fail "$fmt stream produced empty or missing output"
        return
    fi

    # Test stream integrity
    if ! "$BLD" test "$arch" >"$WORK/ts_${fmt}.log" 2>&1; then
        # Some raw libcompression formats may not implement standalone test; still verify extract
        note "$fmt test returned nonzero ($(tail -n 1 "$WORK/ts_${fmt}.log")); checking extract"
    fi

    if ! "$BLD" extract "$arch" -o "$out_file" >"$WORK/xs_${fmt}.log" 2>&1; then
        fail "$fmt stream extract failed: $(cat "$WORK/xs_${fmt}.log")"
        return
    fi

    local actual_file="$out_file"
    if [[ -d "$out_file" ]]; then
        actual_file="$(find "$out_file" -type f | head -n 1)"
    fi
    if [[ -n "$actual_file" && -f "$actual_file" && "$(sha256_file "$actual_file")" == "$SINGLE_SHA" ]]; then
        pass "$fmt raw stream round-trip (SHA-256 match)"
    else
        fail "$fmt raw stream content mismatch (got '$actual_file')"
    fi
}

# Core container formats
rt_archive "zip"     "zip"     0
rt_archive "tar"     "tar"     0
rt_archive "tar.gz"  "tar.gz"  0
rt_archive "tar.bz2" "tar.bz2" 0
rt_archive "tar.xz"  "tar.xz"  0
rt_archive "xar"     "xar"     0
rt_archive "aar"     "aar"     0
rt_archive "iso"     "iso"     1

# Core raw stream formats
rt_stream "gz"    "gz"    0
rt_stream "bz2"   "bz2"   0
rt_stream "xz"    "xz"    0
rt_stream "lz4"   "lz4"   0
rt_stream "br"    "br"    0
rt_stream "lzfse" "lzfse" 0
rt_stream "lzip"  "lz"    0

# Optional detected tool formats
if [[ $HAS_ZSTD -eq 1 ]]; then
    rt_stream  "zstd"    "zst"     0
    rt_archive "tar.zst" "tar.zst" 0
else
    skip "zstd / tar.zst (zstd not installed)"
fi

if [[ $HAS_7ZZ -eq 1 ]]; then
    rt_archive "7z" "7z" 0
else
    note "7zz not installed; testing unencrypted 7z best-effort (optional)"
    rt_archive "7z" "7z" 1
fi

# ============================================================================
# 3. Cross-tool interoperability
# ============================================================================
section "3. Cross-tool interop"

TGZ_FILE="$WORK/rt_tar_gz.tar.gz"
if [[ -s "$TGZ_FILE" ]]; then
    if /usr/bin/tar -tzf "$TGZ_FILE" | grep -q "hello.txt"; then
        TAR_ENTRY="$(/usr/bin/tar -tzf "$TGZ_FILE" | grep 'hello.txt$' | head -n 1)"
        TAR_EXTRACT_SHA="$(/usr/bin/tar -xOzf "$TGZ_FILE" "$TAR_ENTRY" | shasum -a 256 | awk '{print $1}')"
        if [[ "$TAR_EXTRACT_SHA" == "$HELLO_SHA" ]]; then
            pass "/usr/bin/tar -tzf/-xOzf extracts bld's tar.gz bit-identically"
        else
            fail "/usr/bin/tar -xOzf payload mismatch"
        fi
    else
        fail "/usr/bin/tar -tzf did not list hello.txt in bld's tar.gz"
    fi
else
    skip "/usr/bin/tar interop (tar.gz missing)"
fi

ZIP_FILE="$WORK/rt_zip.zip"
if [[ -s "$ZIP_FILE" ]]; then
    if /usr/bin/unzip -l "$ZIP_FILE" | grep -q "hello.txt"; then
        pass "/usr/bin/unzip -l lists bld's standard zip"
    else
        fail "/usr/bin/unzip -l failed to list hello.txt"
    fi
else
    skip "/usr/bin/unzip interop (zip missing)"
fi

if [[ $HAS_ZSTD -eq 1 && -s "$WORK/rts_zstd.zst" ]]; then
    ZSTD_BIN="$(command -v zstd || echo /opt/homebrew/bin/zstd)"
    if "$ZSTD_BIN" -t "$WORK/rts_zstd.zst" >/dev/null 2>&1; then
        pass "zstd -t validates bld's .zst"
    else
        fail "zstd -t rejected bld's .zst"
    fi
else
    skip "zstd -t interop (zstd or .zst unavailable)"
fi

# ============================================================================
# 4. Security: WinZip AES-256 ZIP
# ============================================================================
section "4. Security — WinZip AES-256 ZIP"

AES_PW="bld-super-secret-pw-99"
AES_ZIP="$WORK/aes256.zip"
AES_VERBOSE_LOG="$WORK/aes_verbose.log"
AES_JSON_LOG="$WORK/aes_json.log"

printf '%s\n' "$AES_PW" | "$BLD" compress -f zip --aes256 --password-stdin --verbose -o "$AES_ZIP" "$FIX_DIR" >"$AES_VERBOSE_LOG" 2>&1
AES_RC=$?
if [[ $AES_RC -ne 0 || ! -s "$AES_ZIP" ]]; then
    fail "AES-256 zip compress failed (rc=$AES_RC): $(cat "$AES_VERBOSE_LOG")"
else
    # Verify WinZip 0x9901 extra field with strength 3 (AES-256) in both local & central headers
    AES_CHECK="$(python3 - "$AES_ZIP" <<'PY'
import struct, sys, zipfile

path = sys.argv[1]
with zipfile.ZipFile(path, "r") as zf:
    infos = [i for i in zf.infolist() if not i.is_dir()]
    if not infos:
        print("NO_FILES")
        sys.exit(1)
    for info in infos:
        if info.compress_type != 99:
            print(f"BAD_METHOD:{info.filename}:{info.compress_type}")
            sys.exit(1)
        if not (info.flag_bits & 0x1):
            print(f"NOT_ENCRYPTED_FLAG:{info.filename}:{info.flag_bits:#x}")
            sys.exit(1)
        # Parse central directory extra field
        extra = info.extra
        found_cd = False
        pos = 0
        while pos + 4 <= len(extra):
            tag, sz = struct.unpack_from("<HH", extra, pos)
            data = extra[pos+4:pos+4+sz]
            if tag == 0x9901:
                if len(data) < 7:
                    print(f"SHORT_9901:{info.filename}")
                    sys.exit(1)
                ver, vendor, strength, real_method = struct.unpack_from("<H2sBH", data, 0)
                if vendor != b"AE" or strength != 3:
                    print(f"BAD_9901:{info.filename}:ver={ver}:vendor={vendor}:strength={strength}")
                    sys.exit(1)
                found_cd = True
                break
            pos += 4 + sz
        if not found_cd:
            print(f"MISSING_9901_CD:{info.filename}")
            sys.exit(1)

# Verify 0x9901 strength=3 in local file header raw bytes for EVERY non-directory entry
raw = open(path, "rb").read()
pos = 0
found_lfh_files = 0
while True:
    i = raw.find(b"PK\x03\x04", pos)
    if i < 0:
        break
    fn_len, ex_len = struct.unpack_from("<HH", raw, i + 26)
    name = raw[i + 30 : i + 30 + fn_len].decode("utf-8", "replace")
    lfh_extra = raw[i + 30 + fn_len : i + 30 + fn_len + ex_len]
    pos = i + 30 + fn_len + ex_len
    if name.endswith("/"):
        continue
    found_lfh = False
    p = 0
    while p + 4 <= len(lfh_extra):
        tag, sz = struct.unpack_from("<HH", lfh_extra, p)
        data = lfh_extra[p+4:p+4+sz]
        if tag == 0x9901 and len(data) >= 7:
            ver, vendor, strength, _ = struct.unpack_from("<H2sBH", data, 0)
            if vendor == b"AE" and strength == 3:
                found_lfh = True
                break
        p += 4 + sz
    if not found_lfh:
        print(f"MISSING_9901_LFH:{name}")
        sys.exit(1)
    found_lfh_files += 1
if found_lfh_files != len(infos):
    print(f"LFH_COUNT_MISMATCH:lfh={found_lfh_files},cd={len(infos)}")
    sys.exit(1)

print(f"OK:{len(infos)}_files_AE_strength3")
PY
)"
    if [[ $? -eq 0 ]]; then
        pass "WinZip 0x9901 extra field verified (strength=3 AES-256, $AES_CHECK)"
    else
        fail "WinZip AES-256 header check failed: $AES_CHECK"
    fi

    # Extract with correct password
    AES_OUT_OK="$WORK/aes_ext_ok"
    mkdir -p "$AES_OUT_OK"
    if printf '%s\n' "$AES_PW" | "$BLD" extract "$AES_ZIP" --password-stdin --json -o "$AES_OUT_OK" >"$AES_JSON_LOG" 2>&1; then
        got_h="$(find_extracted_file "$AES_OUT_OK" "hello.txt")"
        if [[ -n "$got_h" && "$(sha256_file "$got_h")" == "$HELLO_SHA" ]]; then
            pass "AES-256 zip extracts cleanly with correct password"
        else
            fail "AES-256 zip extracted content mismatch"
        fi
    else
        fail "AES-256 zip extract with correct password failed: $(cat "$AES_JSON_LOG")"
    fi

    # Extract with wrong password MUST fail non-zero
    AES_OUT_BAD="$WORK/aes_ext_bad"
    mkdir -p "$AES_OUT_BAD"
    printf 'wrong-password-123\n' | "$BLD" extract "$AES_ZIP" --password-stdin -o "$AES_OUT_BAD" >/dev/null 2>&1
    if [[ $? -ne 0 ]]; then
        pass "AES-256 zip rejects wrong password (non-zero)"
    else
        fail "AES-256 zip ACCEPTED wrong password!"
    fi

    # Extract with empty password MUST fail non-zero
    AES_OUT_EMPTY="$WORK/aes_ext_empty"
    mkdir -p "$AES_OUT_EMPTY"
    printf '\n' | "$BLD" extract "$AES_ZIP" --password-stdin -o "$AES_OUT_EMPTY" >/dev/null 2>&1
    if [[ $? -ne 0 ]]; then
        pass "AES-256 zip rejects empty password (non-zero)"
    else
        fail "AES-256 zip ACCEPTED empty password!"
    fi

    # Password must NEVER appear in --verbose or --json logs
    if grep -qF "$AES_PW" "$AES_VERBOSE_LOG" "$AES_JSON_LOG"; then
        fail "PASSWORD LEAKED in --verbose or --json output!"
    else
        pass "AES-256 password absent from --verbose and --json output"
    fi
fi

# ============================================================================
# 5. Security: Encrypted 7z fail-closed
# ============================================================================
section "5. Security — Encrypted 7z fail-closed"

ENC7Z="$WORK/secret.7z"
if [[ $HAS_7ZZ -eq 0 ]]; then
    printf 'strong-password-for-7z\n' | "$BLD" compress -f 7z --aes256 --password-stdin -o "$ENC7Z" "$FIX_DIR" >"$WORK/enc7z.log" 2>&1
    RC7=$?
    if [[ $RC7 -ne 0 && ! -e "$ENC7Z" ]]; then
        pass "Encrypted 7z fails closed without 7zz (rc=$RC7, no file written)"
    else
        fail "Encrypted 7z MUST fail closed without 7zz (rc=$RC7, exists=$(test -e "$ENC7Z" && echo yes || echo no))"
    fi
else
    if printf 'strong-password-for-7z\n' | "$BLD" compress -f 7z --aes256 --password-stdin -o "$ENC7Z" "$FIX_DIR" >/dev/null 2>&1; then
        mkdir -p "$WORK/ext7z_bad"
        printf 'wrong-pw\n' | "$BLD" extract "$ENC7Z" --password-stdin -o "$WORK/ext7z_bad" >/dev/null 2>&1
        if [[ $? -ne 0 ]]; then
            pass "Encrypted 7z created with 7zz and rejects wrong password"
        else
            fail "Encrypted 7z accepted wrong password!"
        fi
    else
        fail "Encrypted 7z creation failed despite 7zz installed"
    fi
fi

# ============================================================================
# 6. Security: AEA password length (>=17 chars)
# ============================================================================
section "6. Security — AEA password length"

AEA_SHORT="$WORK/short.aea"
printf '0123456789abcdef\n' | "$BLD" compress -f aea --password-stdin -o "$AEA_SHORT" "$FIX_DIR" >"$WORK/aea_short.log" 2>&1
RC_AEA_SHORT=$?
if [[ $RC_AEA_SHORT -ne 0 && ! -e "$AEA_SHORT" ]]; then
    pass "AEA rejects 16-char password (fail-closed, rc=$RC_AEA_SHORT)"
else
    fail "AEA MUST reject <=16-char password (rc=$RC_AEA_SHORT, exists=$(test -e "$AEA_SHORT" && echo yes || echo no))"
fi

AEA_OK="$WORK/valid20.aea"
AEA_PW20="0123456789abcdefghij"
if printf '%s\n' "$AEA_PW20" | "$BLD" compress -f aea --password-stdin -o "$AEA_OK" "$FIX_DIR/hello.txt" >"$WORK/aea_ok.log" 2>&1; then
    AEA_EXT="$WORK/aea_ext"
    mkdir -p "$AEA_EXT"
    if printf '%s\n' "$AEA_PW20" | "$BLD" extract "$AEA_OK" --password-stdin -o "$AEA_EXT/hello.txt" >"$WORK/aea_ext.log" 2>&1; then
        got_h="$AEA_EXT/hello.txt"
        if [[ ! -f "$got_h" ]]; then
            got_h="$(find "$AEA_EXT" -type f | head -n 1)"
        fi
        if [[ -n "$got_h" && -f "$got_h" && "$(sha256_file "$got_h")" == "$HELLO_SHA" ]]; then
            pass "AEA 20-char password single-file round-trip succeeded (SHA-256 match)"
        else
            fail "AEA 20-char extract payload mismatch (got '$got_h')"
        fi
    else
        fail "AEA 20-char extract failed: $(cat "$WORK/aea_ext.log")"
    fi
else
    fail "AEA 20-char single-file compress failed: $(tr '\n' ' ' < "$WORK/aea_ok.log" | sed 's/  */ /g' | cut -c1-160)"
fi

# Verify directory input to single-file /usr/bin/aea fails cleanly
AEA_DIR_OUT="$WORK/dir_should_fail.aea"
if printf '%s\n' "$AEA_PW20" | "$BLD" compress -f aea --password-stdin -o "$AEA_DIR_OUT" "$FIX_DIR" >/dev/null 2>&1; then
    fail "AEA accepted a directory directly (expected single-file guard)"
else
    if [[ ! -e "$AEA_DIR_OUT" ]]; then
        pass "AEA cleanly rejects directory input (single-file guard, no file written)"
    else
        fail "AEA left output file after rejecting directory input"
    fi
fi

# ============================================================================
# 7. Security: Zip Slip & absolute path traversal
# ============================================================================
section "7. Security — Zip Slip & path traversal"

EVIL_REL="$WORK/evil_rel.zip"
EVIL_ABS="$WORK/evil_abs.zip"
SLIP_PARENT="$WORK/slip_sandbox"
SLIP_TARGET="$SLIP_PARENT/target"
mkdir -p "$SLIP_TARGET"

python3 - "$EVIL_REL" "$EVIL_ABS" "$ABS_ESCAPE_TARGET" <<'PY'
import sys, zipfile

evil_rel, evil_abs, abs_target = sys.argv[1], sys.argv[2], sys.argv[3]
with zipfile.ZipFile(evil_rel, "w") as zf:
    zf.writestr("../escaped.txt", "PWNED_REL")
with zipfile.ZipFile(evil_abs, "w") as zf:
    zf.writestr(abs_target, "PWNED_ABS")
PY

"$BLD" extract "$EVIL_REL" -o "$SLIP_TARGET" >"$WORK/slip_rel.log" 2>&1
RC_REL=$?
if [[ $RC_REL -ne 0 && ! -e "$SLIP_PARENT/escaped.txt" ]]; then
    pass "Zip Slip '../escaped.txt' rejected (rc=$RC_REL, 0 bytes outside target)"
else
    fail "Zip Slip '../escaped.txt' NOT blocked (rc=$RC_REL, escaped=$(test -e "$SLIP_PARENT/escaped.txt" && echo YES || echo no))"
fi

rm -f "$ABS_ESCAPE_TARGET"
"$BLD" extract "$EVIL_ABS" -o "$SLIP_TARGET" >"$WORK/slip_abs.log" 2>&1
RC_ABS=$?
if [[ $RC_ABS -ne 0 && ! -e "$ABS_ESCAPE_TARGET" ]]; then
    pass "Zip Slip absolute path '$ABS_ESCAPE_TARGET' rejected (rc=$RC_ABS)"
else
    fail "Zip Slip absolute path NOT blocked (rc=$RC_ABS, escaped=$(test -e "$ABS_ESCAPE_TARGET" && echo YES || echo no))"
fi

# ============================================================================
# 8. macOS metadata exclusion (--exclude-mac vs --keep-mac)
# ============================================================================
section "8. macOS metadata exclusion"

MAC_FIX="$WORK/mac_fixture"
mkdir -p "$MAC_FIX/__MACOSX"
printf 'keep me\n' > "$MAC_FIX/keep.txt"
printf 'resource\n' > "$MAC_FIX/._foo"
printf 'dsstore\n' > "$MAC_FIX/.DS_Store"
printf 'macosx\n' > "$MAC_FIX/__MACOSX/bar"

MAC_EXCL="$WORK/mac_excl.zip"
MAC_KEEP="$WORK/mac_keep.zip"

if "$BLD" compress -f zip -o "$MAC_EXCL" "$MAC_FIX" >"$WORK/mac_e.log" 2>&1; then
    mkdir -p "$WORK/mac_ext_excl"
    "$BLD" extract "$MAC_EXCL" -o "$WORK/mac_ext_excl" >/dev/null 2>&1 || true
    if [[ -n "$(find_extracted_file "$WORK/mac_ext_excl" "keep.txt")" ]] \
        && [[ -z "$(find_extracted_file "$WORK/mac_ext_excl" "._foo")" ]] \
        && [[ -z "$(find_extracted_file "$WORK/mac_ext_excl" ".DS_Store")" ]] \
        && [[ -z "$(find "$WORK/mac_ext_excl" -name "__MACOSX" | head -n 1)" ]]; then
        pass "Default (--exclude-mac) strips ._foo, .DS_Store, and __MACOSX/"
    else
        fail "Default (--exclude-mac) leaked macOS metadata files"
    fi
else
    fail "macOS metadata exclude compress failed: $(cat "$WORK/mac_e.log")"
fi

if "$BLD" compress -f zip --keep-mac -o "$MAC_KEEP" "$MAC_FIX" >"$WORK/mac_k.log" 2>&1; then
    mkdir -p "$WORK/mac_ext_keep"
    "$BLD" extract "$MAC_KEEP" --keep-mac -o "$WORK/mac_ext_keep" >/dev/null 2>&1 || true
    if [[ -n "$(find_extracted_file "$WORK/mac_ext_keep" "keep.txt")" ]] \
        && [[ -n "$(find_extracted_file "$WORK/mac_ext_keep" "._foo")" ]] \
        && [[ -n "$(find_extracted_file "$WORK/mac_ext_keep" ".DS_Store")" ]] \
        && [[ -n "$(find_extracted_file "$WORK/mac_ext_keep" "bar")" ]]; then
        pass "--keep-mac preserves ._foo, .DS_Store, and __MACOSX/bar (compress + extract)"
    else
        fail "--keep-mac dropped macOS metadata files"
    fi
else
    fail "--keep-mac compress failed: $(cat "$WORK/mac_k.log")"
fi

# ============================================================================
# 9. Split volumes & rejoin (bit-exact SHA-256)
# ============================================================================
section "9. Split volumes & rejoin"

SPLIT_SRC="$WORK/random_220k.bin"
dd if=/dev/urandom of="$SPLIT_SRC" bs=1024 count=220 >/dev/null 2>&1
SPLIT_SRC_SHA="$(sha256_file "$SPLIT_SRC")"
SPLIT_ARCH="$WORK/split_test.tar"

if "$BLD" compress -f tar --split 64KiB -o "$SPLIT_ARCH" "$SPLIT_SRC" >"$WORK/split.log" 2>&1; then
    PART_COUNT="$(find "$WORK" -maxdepth 1 -name 'split_test.tar.*' | wc -l | tr -d ' ')"
    FIRST_PART="$(find "$WORK" -maxdepth 1 -name 'split_test.tar.001' | head -n 1)"
    if [[ "$PART_COUNT" -ge 2 && -n "$FIRST_PART" ]]; then
        REJOINED="$WORK/rejoined.tar"
        if "$BLD" rejoin "$FIRST_PART" -o "$REJOINED" >"$WORK/rejoin.log" 2>&1; then
            mkdir -p "$WORK/split_ext"
            if "$BLD" extract "$REJOINED" -o "$WORK/split_ext" >/dev/null 2>&1; then
                GOT_BIN="$(find_extracted_file "$WORK/split_ext" "random_220k.bin")"
                if [[ -n "$GOT_BIN" && "$(sha256_file "$GOT_BIN")" == "$SPLIT_SRC_SHA" ]]; then
                    pass "compress --split 64KiB ($PART_COUNT parts) + rejoin + extract matches SHA-256"
                else
                    fail "Rejoined tar extracted payload SHA-256 mismatch"
                fi
            else
                fail "Failed to extract rejoined tar archive"
            fi
        else
            fail "bld rejoin failed: $(cat "$WORK/rejoin.log")"
        fi
    else
        fail "Expected >=2 split parts including .001, got count=$PART_COUNT"
    fi
else
    fail "compress --split 64KiB failed: $(cat "$WORK/split.log")"
fi

# ============================================================================
# 10. Trash safety (failing job MUST leave originals intact)
# ============================================================================
section "10. Trash safety"

TRASH_ORIG="$WORK/precious_original.txt"
printf 'DO NOT TRASH ON FAILURE\n' > "$TRASH_ORIG"
TRASH_SHA="$(sha256_file "$TRASH_ORIG")"

# Case A: unsupported option (--aes256 on tar) with --trash
"$BLD" compress -f tar --aes256 --trash -o "$WORK/never.tar" "$TRASH_ORIG" </dev/null >/dev/null 2>&1 || true
if [[ -f "$TRASH_ORIG" && "$(sha256_file "$TRASH_ORIG")" == "$TRASH_SHA" ]]; then
    pass "Failing job (tar + --aes256 + --trash) left original intact"
else
    fail "Original file MISSING or MODIFIED after failed tar --aes256 --trash!"
fi

# Case B: missing tool / fail-closed encrypted 7z with --trash
if [[ $HAS_7ZZ -eq 0 ]]; then
    printf 'secret-pw\n' | "$BLD" compress -f 7z --aes256 --password-stdin --trash -o "$WORK/never.7z" "$TRASH_ORIG" >/dev/null 2>&1 || true
    if [[ -f "$TRASH_ORIG" && "$(sha256_file "$TRASH_ORIG")" == "$TRASH_SHA" ]]; then
        pass "Failing job (encrypted 7z without 7zz + --trash) left original intact"
    else
        fail "Original file MISSING or MODIFIED after failed 7z --trash!"
    fi
fi

# Case C: wrong password verification / bad format with --trash
"$BLD" compress -f bogusfmt --trash -o "$WORK/never.bogus" "$TRASH_ORIG" >/dev/null 2>&1 || true
if [[ -f "$TRASH_ORIG" && "$(sha256_file "$TRASH_ORIG")" == "$TRASH_SHA" ]]; then
    pass "Failing job (invalid format + --trash) left original intact"
else
    fail "Original file MISSING or MODIFIED after invalid format --trash!"
fi

# ============================================================================
# 11. --separate & --select
# ============================================================================
section "11. --separate & --select"

SEP_DIR="$WORK/sep_out"
mkdir -p "$SEP_DIR"
ITEM_A="$WORK/item_alpha.txt"
ITEM_B="$WORK/item_beta.txt"
printf 'alpha content\n' > "$ITEM_A"
printf 'beta content\n' > "$ITEM_B"

if (cd "$SEP_DIR" && "$BLD" compress -f zip --separate "$ITEM_A" "$ITEM_B" >"$WORK/sep.log" 2>&1); then
    ZIP_COUNT="$(find "$SEP_DIR" -maxdepth 1 -name '*.zip' | wc -l | tr -d ' ')"
    if [[ "$ZIP_COUNT" -ge 2 ]]; then
        pass "--separate created $ZIP_COUNT distinct archives"
    else
        # Check if written next to input items instead of CWD
        NEAR_COUNT="$(find "$WORK" -maxdepth 1 -name 'item_*.zip' | wc -l | tr -d ' ')"
        if [[ "$NEAR_COUNT" -ge 2 ]]; then
            pass "--separate created $NEAR_COUNT distinct archives next to inputs"
        else
            fail "--separate expected 2 archives (cwd=$ZIP_COUNT, next_to_input=$NEAR_COUNT)"
        fi
    fi
else
    fail "--separate failed: $(cat "$WORK/sep.log")"
fi

if [[ -s "$ZIP_FILE" ]]; then
    SEL_OUT="$WORK/sel_ext"
    mkdir -p "$SEL_OUT"
    # Match exact entry path reported by bld list
    ENTRY_PATH="$("$BLD" list "$ZIP_FILE" 2>/dev/null | grep -oE '[^ ]*hello\.txt' | head -n 1)"
    ENTRY_PATH="${ENTRY_PATH:-hello.txt}"
    if "$BLD" extract "$ZIP_FILE" --select "$ENTRY_PATH" -o "$SEL_OUT" >"$WORK/sel.log" 2>&1; then
        GOT_SEL="$(find_extracted_file "$SEL_OUT" "hello.txt")"
        GOT_OTHER="$(find_extracted_file "$SEL_OUT" "nested.txt")"
        if [[ -n "$GOT_SEL" && -z "$GOT_OTHER" && "$(sha256_file "$GOT_SEL")" == "$HELLO_SHA" ]]; then
            pass "--select extracted only '$ENTRY_PATH'"
        else
            fail "--select result wrong (selected='$GOT_SEL', unexpected_sibling='$GOT_OTHER')"
        fi
    else
        fail "--select failed for '$ENTRY_PATH': $(cat "$WORK/sel.log")"
    fi
else
    skip "--select (rt_zip.zip missing)"
fi

# ============================================================================
# 12. Regressions from independent review (#1, #2, #3, #6)
# ============================================================================
section "12. Review regressions (sys xar, UTF-8 pw/names, empty streams)"

# #1: System-created /usr/bin/xar -cf extraction byte-exactness
if command -v /usr/bin/xar >/dev/null 2>&1; then
    SYSXAR_SRC="$WORK/sysxar_src"
    mkdir -p "$SYSXAR_SRC"
    # Create exact 44 B and 58 B files
    python3 - "$SYSXAR_SRC/nested.txt" "$SYSXAR_SRC/hello.txt" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"N" * 43 + b"\n")
open(sys.argv[2], "wb").write(b"H" * 57 + b"\n")
PY
    SYSXAR_H_SHA="$(sha256_file "$SYSXAR_SRC/hello.txt")"
    SYSXAR_N_SHA="$(sha256_file "$SYSXAR_SRC/nested.txt")"
    SYSXAR_FILE="$WORK/sys.xar"
    SYSXAR_EXT="$WORK/sysxar_ext"
    mkdir -p "$SYSXAR_EXT"
    if (cd "$WORK" && /usr/bin/xar -cf "$SYSXAR_FILE" sysxar_src >/dev/null 2>&1); then
        if "$BLD" extract "$SYSXAR_FILE" -o "$SYSXAR_EXT" >"$WORK/sysxar.log" 2>&1; then
            got_sh="$(find_extracted_file "$SYSXAR_EXT" "hello.txt")"
            got_sn="$(find_extracted_file "$SYSXAR_EXT" "nested.txt")"
            if [[ -n "$got_sh" && -n "$got_sn" \
                && "$(stat -f%z "$got_sh")" == "58" \
                && "$(stat -f%z "$got_sn")" == "44" \
                && "$(sha256_file "$got_sh")" == "$SYSXAR_H_SHA" \
                && "$(sha256_file "$got_sn")" == "$SYSXAR_N_SHA" ]]; then
                pass "System /usr/bin/xar archive extracts byte-exact (44 B + 58 B, no prior-entry tail)"
            else
                fail "System xar extraction corrupted (hello size=$(test -n "$got_sh" && stat -f%z "$got_sh" || echo missing), nested size=$(test -n "$got_sn" && stat -f%z "$got_sn" || echo missing))"
            fi
        else
            fail "bld extract failed on system xar: $(cat "$WORK/sysxar.log")"
        fi
    else
        skip "Could not create /usr/bin/xar fixture"
    fi
else
    skip "/usr/bin/xar not available"
fi

# #2: Non-ASCII UTF-8 password via --password-stdin
UTF8_PW="pässword-123"
UTF8_PW_ASCII="pssword-123"
UTF8_ZIP="$WORK/utf8_pw.zip"
if printf '%s\n' "$UTF8_PW" | "$BLD" compress -f zip --aes256 --password-stdin -o "$UTF8_ZIP" "$FIX_DIR/hello.txt" >"$WORK/utf8pw_c.log" 2>&1; then
    mkdir -p "$WORK/utf8pw_bad" "$WORK/utf8pw_ok"
    if printf '%s\n' "$UTF8_PW_ASCII" | "$BLD" extract "$UTF8_ZIP" --password-stdin -o "$WORK/utf8pw_bad" >/dev/null 2>&1; then
        fail "UTF-8 password silently stripped! ASCII-only '$UTF8_PW_ASCII' unlocked archive created with '$UTF8_PW'"
    else
        if printf '%s\n' "$UTF8_PW" | "$BLD" extract "$UTF8_ZIP" --password-stdin -o "$WORK/utf8pw_ok" >"$WORK/utf8pw_ok.log" 2>&1; then
            got_uh="$(find_extracted_file "$WORK/utf8pw_ok" "hello.txt")"
            if [[ -n "$got_uh" && "$(sha256_file "$got_uh")" == "$HELLO_SHA" ]]; then
                pass "Non-ASCII UTF-8 password preserved (accepts 'pässword-123', rejects 'pssword-123')"
            else
                fail "UTF-8 password extracted payload mismatch"
            fi
        else
            fail "UTF-8 password failed to unlock its own archive: $(cat "$WORK/utf8pw_ok.log")"
        fi
    fi
else
    fail "UTF-8 password compress failed: $(cat "$WORK/utf8pw_c.log")"
fi

# #3: Non-ASCII UTF-8 filename listing / JSON / extraction
UNI_NAME="日本語 file.txt"
UNI_SRC="$WORK/$UNI_NAME"
UNI_ZIP="$WORK/uni_space.zip"
printf 'Unicode payload\n' > "$UNI_SRC"
UNI_SHA="$(sha256_file "$UNI_SRC")"
if "$BLD" compress -f zip -o "$UNI_ZIP" "$UNI_SRC" >"$WORK/uni_c.log" 2>&1; then
    UNI_LIST="$("$BLD" list "$UNI_ZIP" 2>&1)"
    UNI_JSON="$("$BLD" list --json "$UNI_ZIP" 2>&1)"
    UNI_OK=1
    if [[ "$UNI_LIST" != *"$UNI_NAME"* ]]; then
        fail "UTF-8 filename mangled in bld list text output: $UNI_LIST"
        UNI_OK=0
    fi
    if ! python3 - "$UNI_NAME" "$UNI_JSON" <<'PY'
import json, sys
target = sys.argv[1]
raw = sys.argv[2].strip()
found = False
for line in raw.splitlines():
    line = line.strip()
    if not line:
        continue
    obj = json.loads(line)
    if target in str(obj.get("path", "")):
        found = True
        break
sys.exit(0 if found else 1)
PY
    then
        fail "UTF-8 filename mangled or missing in bld list --json: $UNI_JSON"
        UNI_OK=0
    fi
    mkdir -p "$WORK/uni_ext"
    if ! "$BLD" extract "$UNI_ZIP" --select "$UNI_NAME" -o "$WORK/uni_ext" >"$WORK/uni_x.log" 2>&1; then
        fail "UTF-8 filename --select failed: $(cat "$WORK/uni_x.log")"
        UNI_OK=0
    else
        got_u="$(find_extracted_file "$WORK/uni_ext" "$UNI_NAME")"
        if [[ -z "$got_u" || "$(sha256_file "$got_u")" != "$UNI_SHA" ]]; then
            fail "UTF-8 filename extraction mismatch (got '$got_u')"
            UNI_OK=0
        fi
    fi
    if [[ $UNI_OK -eq 1 ]]; then
        pass "UTF-8 filename '$UNI_NAME' preserved across list, list --json, --select, and extract"
    fi
else
    fail "UTF-8 filename compress failed: $(cat "$WORK/uni_c.log")"
fi

# #6: Zero-byte .gz / .bz2 / .xz compress / verify / extract round-trip
EMPTY_FILE="$WORK/empty.txt"
: > "$EMPTY_FILE"
for efmt in gz bz2 xz; do
    E_ARCH="$WORK/empty.${efmt}"
    E_OUT="$WORK/empty_out_${efmt}.txt"
    if "$BLD" compress -f "$efmt" -o "$E_ARCH" "$EMPTY_FILE" >"$WORK/ec_${efmt}.log" 2>&1 \
        && "$BLD" test "$E_ARCH" >"$WORK/et_${efmt}.log" 2>&1 \
        && "$BLD" extract "$E_ARCH" -o "$E_OUT" >"$WORK/ex_${efmt}.log" 2>&1; then
        actual_e="$E_OUT"
        [[ -d "$E_OUT" ]] && actual_e="$(find "$E_OUT" -type f | head -n 1)"
        if [[ -n "$actual_e" && -f "$actual_e" && "$(stat -f%z "$actual_e")" == "0" ]]; then
            pass "Zero-byte .$efmt round-trip (compress/test/extract = 0 B)"
        else
            fail "Zero-byte .$efmt extracted wrong size (file='$actual_e')"
        fi
    else
        fail "Zero-byte .$efmt failed (c=$(cat "$WORK/ec_${efmt}.log") t=$(cat "$WORK/et_${efmt}.log" 2>/dev/null) x=$(cat "$WORK/ex_${efmt}.log" 2>/dev/null))"
    fi
done

# ============================================================================
# 13. Linkage (no Homebrew/local dylibs) & stripped Mach-O sizes
# ============================================================================
section "13. Linkage & binary sizes"

OTOOL_OUT="$(otool -L "$BLD" 2>&1)"
echo "$OTOOL_OUT" | sed 's/^/  /'
if echo "$OTOOL_OUT" | grep -qE '(/opt/homebrew|/usr/local)'; then
    fail "dist/bld links a Homebrew or /usr/local dylib!"
else
    pass "dist/bld has ZERO /opt/homebrew or /usr/local runtime dylib dependencies"
fi

if codesign --verify --strict "$BLD" >/dev/null 2>&1; then
    pass "dist/bld code signature valid"
else
    fail "dist/bld code signature invalid (run: codesign --force --sign - $BLD)"
fi

BLD_BYTES="$(stat -f%z "$BLD")"
note "dist/bld size: $BLD_BYTES bytes ($(( (BLD_BYTES + 512) / 1024 )) KB)"
if command -v size >/dev/null 2>&1; then
    size "$BLD" | sed 's/^/  /'
fi

if [[ -x "$APP_BIN" ]]; then
    APP_OTOOL="$(otool -L "$APP_BIN" 2>&1)"
    if echo "$APP_OTOOL" | grep -qE '(/opt/homebrew|/usr/local)'; then
        fail "dist/bld.app links a Homebrew or /usr/local dylib!"
    else
        pass "dist/bld.app has ZERO /opt/homebrew or /usr/local runtime dylib dependencies"
    fi
    APP_BYTES="$(stat -f%z "$APP_BIN")"
    note "dist/bld.app/Contents/MacOS/bld size: $APP_BYTES bytes ($(( (APP_BYTES + 512) / 1024 )) KB)"
else
    note "dist/bld.app not built yet; skipping GUI binary check"
fi

# ============================================================================
# Summary
# ============================================================================
printf "\n%sSummary:%s %d passed, %d failed, %d skipped\n" \
    "$C_CYAN" "$C_RESET" "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"

[[ $FAIL_COUNT -eq 0 ]]
