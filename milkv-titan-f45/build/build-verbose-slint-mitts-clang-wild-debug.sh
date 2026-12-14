#!/bin/bash
# Build slint's own slint-compiler and slint-lsp with mitts on Milk-V Titan /
# Fedora 45 riscv64, with all three bug workarounds stacked. See ../README.md.
#
# This is a SEPARATE tree from the rucd-editor workspace. It runs against a git
# worktree of the slint checkout so the pristine ~/slint stays untouched:
#
#   git -C ~/slint worktree add /home/fedora/milkv-titan-f45-vibe-jcode/slint-mitts-test-sam v1.19.1
#
# What differs from the plain cargo recipe: only `cargo` -> `mitts`, plus the three
# workarounds. Env vars and flags are otherwise the known-good set, kept verbatim.
#
#   Bug 1  euclid/serde feature not propagated  -> [patch.crates-io] to patched euclid
#   Bug 2  Qt backend scan stall                -> --exclude i-slint-backend-qt
#   Bug 3  rerun-if-changed=/usr/lib64 stall    -> PKG_CONFIG_PATH shim
#   Bug 4  patch + stale lock false ambiguity   -> cargo update -p euclid
#
# Bug 1 applies to slint-compiler / slint-lsp because they transitively enable
# i-slint-common/serde. It does NOT apply to rucd-editor; see README.
#
# Do not build slint examples or demos; only the two targets below are wanted.
set -euo pipefail

# The patch step below mutates the worktree, so a dry run has to bail out before it,
# not just before the build. Otherwise DRY_RUN=1 still edits Cargo.toml and rewrites
# Cargo.lock.
if [ "${DRY_RUN:-}" = "1" ]; then
  echo "DRY_RUN=1: nothing will be patched and nothing will be built."
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-/home/fedora/milkv-titan-f45-vibe-jcode/slint-mitts-test-sam}"
EUCLID_PATCHED="${EUCLID_PATCHED:-/home/fedora/milkv-titan-f45-vibe-jcode/euclid-0.22.14-patched-sam}"
SHIM_ROOT="${SHIM_ROOT:-$HOME/.local/share/milkv-titan-f45/shim}"
# Was /mnt/rust-ramdisk/pkgconfig-empty, which is tmpfs and gone after reboot.
JOBS="${JOBS:-8}"
DRY_RUN="${DRY_RUN:-}"

[ -d "$SRC" ] || { echo "missing slint worktree: $SRC
create with:  git -C ~/slint worktree add $SRC v1.19.1"; exit 1; }

# --- Bug 1 + Bug 4 -------------------------------------------------------------
if [ "${DRY_RUN:-}" != "1" ] && [ ! -d "$EUCLID_PATCHED" ]; then
  echo "== applying euclid patch to a copy of the registry source =="
  REG="$(ls -d "$HOME"/.cargo/registry/src/*/euclid-0.22.14 | head -1)"
  [ -d "$REG" ] || { echo "euclid 0.22.14 not in cargo registry cache; run once with cargo first"; exit 1; }
  cp -r "$REG" "$EUCLID_PATCHED"
  patch -p1 -d "$EUCLID_PATCHED" < "$HERE/../patches/euclid-0.22.14-serde-feature.diff"
fi

if [ "${DRY_RUN:-}" != "1" ] && ! grep -q "euclid-0.22.14-patched" "$SRC/Cargo.toml"; then
  [ -f "$SRC/Cargo.toml.pristine-bak" ] || cp "$SRC/Cargo.toml" "$SRC/Cargo.toml.pristine-bak"
  printf '\n[patch.crates-io]\neuclid = { path = "%s" }\n' "$EUCLID_PATCHED" >> "$SRC/Cargo.toml"
  echo "== added euclid [patch.crates-io] to $SRC/Cargo.toml =="
  # Bug 4: without this, mitts reports a false "Ambiguous dependency specification
  # 'euclid' in Cargo.lock" because the lock still names the registry source.
  ( cd "$SRC" && cargo update -p euclid )
fi

# --- env: known-good recipe, verbatim -----------------------------------------
export PATH="$HOME/.cargo/bin:$PATH"
export RUSTUP_TOOLCHAIN=nightly
export CLANGCC=clang
export CLANGCXX=clang++
# CC/CXX for the cc crate used by -sys build scripts; without them cc auto-detects
# and picks gcc. (cc honours CC, CXX, AR, RANLIB, CROSS_COMPILE but not LD.)
export CC=clang
export CXX=clang++
export SKIA_USE_SYSTEM_LIBS=1
export SKIA_SRC_DIR="${SKIA_SRC_DIR:-/home/fedora/skia}"
export BINDGEN_EXTRA_CLANG_ARGS="-I/usr/include/c++/16 -I/usr/include/c++/16/riscv64-redhat-linux -I/usr/include"
export RUSTFLAGS="-C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=wild"

# --- Bug 3 ---------------------------------------------------------------------
if [ ! -f "$SHIM_ROOT/pc/fontconfig.pc" ]; then
  echo "== generating pkg-config shim =="
  SHIM_ROOT="$SHIM_ROOT" bash "$HERE/../shim/make-pkgconfig-shim.sh" | tail -3
fi
export PKG_CONFIG_PATH="$SHIM_ROOT/pc"

# Target dir on NVMe, NOT the ramdisk. Ramdisk has limited space and a full slint target
# is around 11G, so building there risks filling tmpfs and failing spuriously.
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$SRC/target}"
export TMPDIR="${TMPDIR:-/mnt/rust-ramdisk/tmp}"
mkdir -p "$CARGO_TARGET_DIR" "$TMPDIR"

echo "=== build command ==="
echo "  src              $SRC"
echo "  target dir       $CARGO_TARGET_DIR"
echo "  PKG_CONFIG_PATH  $PKG_CONFIG_PATH"
echo "  euclid patch     $EUCLID_PATCHED"
echo "  mitts build -v --release -j $JOBS -p slint-compiler -p slint-lsp --exclude i-slint-backend-qt"
echo
[ "$DRY_RUN" = "1" ] && { echo "DRY_RUN=1: nothing built."; exit 0; }
echo

cd "$SRC"
# The name promises -v, and the -v log is the only proof of which linker ran, so it has
# to be persisted. Without this the evidence is lost the moment the terminal closes.
LOG_DIR="${LOG_DIR:-$HOME/.local/share/milkv-titan-f45/logs}"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/$(basename "${BASH_SOURCE[0]}" .sh)-$(date +%Y%m%d-%H%M%S).log"
echo "  log              $LOG"
START=$(date +%s)
time mitts build -v --release -j "$JOBS" -p slint-compiler -p slint-lsp \
  --exclude i-slint-backend-qt 2>&1 | tee "$LOG"
WALL=$(( $(date +%s) - START ))
echo "TIMING slint wall=${WALL}s"
echo "gcc-family invocations in log: $(grep -cE '(^|[ /])(gcc|collect2|ld\.bfd|cc1plus)( |$)' "$LOG" || true)"
echo "linker lines:      $(grep -cE 'linker .*with' "$LOG" || true)"
echo "binaries: $CARGO_TARGET_DIR/release/slint-compiler , slint-lsp"
echo
echo "To restore the pristine worktree manifest:"
echo "  cp $SRC/Cargo.toml.pristine-bak $SRC/Cargo.toml && (cd $SRC && cargo update -p euclid)"
