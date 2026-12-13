#!/bin/bash
# Build rucd-editor with mitts + clang + wild on Milk-V Titan / Fedora 45 riscv64.
# See ../README.md. No source or manifest patches are needed for this target; the
# only requirement is the pkg-config shim for Bug 3.
#
# Non-interactive by design. Override anything with an env var of the same name.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$(cd "$HERE/../.." && pwd)"

export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-nightly}"
export PATH="$HOME/.cargo/bin:$PATH"

# Bug 3: keep pkg-config from handing yeslogic-fontconfig-sys a /usr/lib64 link path,
# which it turns into cargo:rerun-if-changed=/usr/lib64 and stalls mitts.
SHIM_ROOT="${SHIM_ROOT:-$HOME/.local/share/milkv-titan-f45/shim}"
if [ ! -f "$SHIM_ROOT/pc/fontconfig.pc" ]; then
  echo "== shim missing, generating =="
  SHIM_ROOT="$SHIM_ROOT" bash "$HERE/../shim/make-pkgconfig-shim.sh" | tail -3
fi
export PKG_CONFIG_PATH="$SHIM_ROOT/pc"

# Known-good recipe: clang driver with wild as the backend linker.
export RUSTFLAGS="${RUSTFLAGS:--C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=wild}"
# Keep scratch off tmpfs-sized surprises but out of the repo.
export TMPDIR="${TMPDIR:-/mnt/rust-ramdisk/tmp}"
mkdir -p "$TMPDIR"

# Never clobber the existing target/ used by cargo builds.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$WORKSPACE/target-mitts}"
mkdir -p "$CARGO_TARGET_DIR"

# mitts cache belongs on NVMe, not the ramdisk (default is already right).
export MITTS_CACHE_DIR="${MITTS_CACHE_DIR:-$HOME/.cache/mitts}"

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"

cd "$WORKSPACE"

# Submodules must be present or the workspace will not resolve.
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

echo "=== build command ==="
echo "  workspace        $WORKSPACE"
echo "  target dir       $CARGO_TARGET_DIR"
echo "  PKG_CONFIG_PATH  $PKG_CONFIG_PATH"
echo "  RUSTFLAGS        $RUSTFLAGS"
echo "  cache            $MITTS_CACHE_DIR"
echo "  mitts build -v --release -j $JOBS -p $PACKAGE"
echo

# -v keeps the rustc invocations and the linker report in the log, which is how the
# Bug 1 / Bug 3 diagnoses were made. Keep it.
mitts build -v --release -j "$JOBS" -p "$PACKAGE"

BIN="$CARGO_TARGET_DIR/release/rucd-editor"
echo
echo "=== result ==="
if [ -x "$BIN" ]; then
  ls -la "$BIN"
  echo "linked with:"; ldd "$BIN" | grep -E "fontconfig|EGL|gbm" || true
else
  echo "expected binary not found: $BIN"; exit 1
fi
echo "done: $BIN"
