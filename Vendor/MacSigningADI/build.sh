#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Usage: $0 /path/to/mac-signing-adi" >&2
    exit 2
fi

source_dir="$(cd "$(dirname "$0")" && pwd)"
output="$1"
architecture="${MACADI_ARCH:-$(uname -m)}"
case "$architecture" in
    arm64|x86_64) ;;
    *) echo "Unsupported macOS host architecture: $architecture" >&2; exit 2 ;;
esac

if [[ -n "${MACADI_BUILD_DIR:-}" ]]; then
    build_dir="$MACADI_BUILD_DIR"
    mkdir -p "$build_dir"
else
    build_dir="$(mktemp -d "${TMPDIR:-/tmp}/worktracker-mac-signing-adi.XXXXXX")"
    trap 'rm -rf "$build_dir"' EXIT
fi
build_dir="$(cd "$build_dir" && pwd)"

cmake_path="${CMAKE:-$(command -v cmake || true)}"
if [[ -z "$cmake_path" ]]; then
    cmake_path="$build_dir/cmake-wheel/cmake/data/bin/cmake"
    if [[ ! -x "$cmake_path" ]]; then
        python3 -m pip --disable-pip-version-check install --no-deps --only-binary=:all: \
            --target "$build_dir/cmake-wheel" cmake==3.31.10
    fi
fi

options=()
if [[ -n "${MACADI_UNICORN_ARCHIVE:-}" ]]; then
    options+=("-DMACADI_UNICORN_ARCHIVE=$MACADI_UNICORN_ARCHIVE")
fi

export ARCHFLAGS="-arch $architecture"
# Unicorn uses its bundled GLib compatibility code. QEMU's configure still
# checks for a pkg-config executable before probing the compiler.
export PKG_CONFIG="${PKG_CONFIG:-$(command -v pkg-config || printf '%s' /usr/bin/false)}"
"$cmake_path" -S "$source_dir" -B "$build_dir/compile" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$architecture" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    "${options[@]+"${options[@]}"}"
"$cmake_path" --build "$build_dir/compile" --target mac-signing-adi \
    --parallel "${MACADI_BUILD_JOBS:-4}"
mkdir -p "$(dirname "$output")"
install -m 0755 "$build_dir/compile/mac-signing-adi" "$output"
