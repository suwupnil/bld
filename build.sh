#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.blood/bin:$PATH"
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

mkdir -p "$ROOT/dist"

BUILD_CLI=1
BUILD_GUI=1
for arg in "$@"; do
    case "$arg" in
        --cli-only) BUILD_GUI=0 ;;
        --gui-only) BUILD_CLI=0 ;;
        -h|--help)
            echo "Usage: ./build.sh [--cli-only | --gui-only]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

sign_and_report() {
    local bin="$1"
    local label="$2"
    local os="$(uname -s)"
    case "$os" in
        Darwin)
            strip "$bin"
            # Required on macOS arm64: strip invalidates the linker's ad-hoc signature (exit 137 without re-sign).
            codesign --force --sign - "$bin"
            codesign --verify --strict "$bin"
            local bytes
            bytes="$(stat -f%z "$bin")"
            echo "=== ${label}: ${bin} ==="
            echo "stripped+signed size: ${bytes} bytes"
            echo "otool -L:"
            otool -L "$bin"
            ;;
        *)
            # Linux / Windows (Git Bash): strip if available, report size only.
            if command -v strip >/dev/null 2>&1; then strip "$bin"; fi
            local bytes
            bytes="$(stat -c%s "$bin" 2>/dev/null || stat -f%z "$bin")"
            echo "=== ${label}: ${bin} ==="
            echo "stripped size: ${bytes} bytes"
            ;;
    esac
}

if [[ "$BUILD_CLI" -eq 1 ]]; then
    CLI_OUT="$ROOT/dist/bld"
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*|Windows*) CLI_OUT="$ROOT/dist/bld.exe" ;;
    esac
    echo ">>> Building CLI ($CLI_OUT)..."
    blood build bld.cli.main --release --opt z --lto full -o "$CLI_OUT"
    sign_and_report "$CLI_OUT" "CLI"
fi

if [[ "$BUILD_GUI" -eq 1 ]]; then
    if [[ "$(uname -s)" != "Darwin" ]]; then
        echo ">>> Skipping GUI bundle (macOS-only AppKit/Metal; not on $(uname -s))."
    elif [[ -f "$ROOT/gui/package.blood" && -f "$ROOT/native/shim_gui.m" ]]; then
        echo ">>> Building GUI bundle (dist/bld.app)..."
        GUI_PKG="$ROOT/build/gui-pkg"
        APP_STAGE="$ROOT/dist/.bld.app.staging"
        rm -rf "$GUI_PKG" "$APP_STAGE"
        mkdir -p "$GUI_PKG/src" "$GUI_PKG/native" "$APP_STAGE/Contents/MacOS" "$APP_STAGE/Contents/Resources"

        # Blood 0.0.22 requires src/include_dirs/c_sources to stay inside the package directory.
        cp "$ROOT/gui/package.blood" "$GUI_PKG/package.blood"
        cp "$ROOT/src/core.blood" "$ROOT/src/gui.blood" "$GUI_PKG/src/"
        cp "$ROOT/native/bld_shim.h" "$ROOT/native/bld_portable.h" "$ROOT/native/shim_gui.h" \
           "$ROOT/native/shim_archive.c" "$ROOT/native/shim_platform.c" \
           "$ROOT/native/shim_gui.m" "$GUI_PKG/native/"

        (cd "$GUI_PKG" && blood build bld.gui.main --release --opt z --lto full -o "$APP_STAGE/Contents/MacOS/bld")

        strip "$APP_STAGE/Contents/MacOS/bld"

        if [[ -f "$ROOT/macos/Info.plist" ]]; then
            cp "$ROOT/macos/Info.plist" "$APP_STAGE/Contents/Info.plist"
            plutil -lint "$APP_STAGE/Contents/Info.plist" >/dev/null
        fi
        if [[ -f "$ROOT/macos/AppIcon.icns" ]]; then
            cp "$ROOT/macos/AppIcon.icns" "$APP_STAGE/Contents/Resources/AppIcon.icns"
        fi
        if [[ -f "$ROOT/native/bld_shaders.metal" ]]; then
            cp "$ROOT/native/bld_shaders.metal" "$APP_STAGE/Contents/Resources/bld_shaders.metal"
        fi

        codesign --force --sign - "$APP_STAGE/Contents/MacOS/bld"
        codesign --force --sign - "$APP_STAGE"
        codesign --verify --strict "$APP_STAGE"

        rm -rf "$ROOT/dist/bld.app"
        mv "$APP_STAGE" "$ROOT/dist/bld.app"

        GUI_BIN="$ROOT/dist/bld.app/Contents/MacOS/bld"
        GUI_BYTES="$(stat -f%z "$GUI_BIN")"
        echo "=== GUI: ${GUI_BIN} ==="
        echo "stripped+signed size: ${GUI_BYTES} bytes"
        echo "otool -L:"
        otool -L "$GUI_BIN"
    else
        echo ">>> Skipping GUI bundle (gui/package.blood or native/shim_gui.m not present yet)."
    fi
fi
