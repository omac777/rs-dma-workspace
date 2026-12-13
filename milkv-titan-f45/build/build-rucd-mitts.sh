#!/bin/bash
# Build rucd-editor with mitts on Milk-V Titan / Fedora 45 riscv64.
# See ../README.md. No source or manifest patches are needed for this target; the
# only requirement is the pkg-config shim for Bug 3.
#
# Non-interactive. Every knob is an env var so a clone can reproduce a run exactly:
#
#   LINKER=wild|mitts   linker recipe. wild (default) = clang driver + wild backend,
#                       which is the known-good configuration.
#                       mitts = pass --linker=mitts and DROP the clang/wild flags,
#                       because mitts refuses --linker=mitts together with
#                       -C linker=clang. In this mode the link step is gcc +
#                       mitts-link and wild is NOT used.
#   CACHE=on|off        off adds --no-cache for a genuinely cold timing measurement.
#   JOBS=n              mitts -j, default 8.
#   PACKAGE=name        cargo package, default rs-dma-uml-collab-diagram.
#   DRY_RUN=1           print the resolved command and exit without building.
#   RUSTFLAGS, CARGO_TARGET_DIR, PKG_CONFIG_PATH, SHIM_ROOT, MITTS_CACHE_DIR, TMPDIR,
#                       LOG  all overridable.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="$(cd "$HERE/../.." && pwd)"

export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-nightly}"
export PATH="$HOME/.cargo/bin:$PATH"

# Policy: no gcc, no GNU ld, on this board. clang is both the C/C++ compiler and the link
# driver, wild is the link backend. CC/CXX must be set explicitly because the cc crate
# (used by -sys build scripts) otherwise auto-detects and picks gcc. Verified list in
# cc-1.x src/lib.rs: it honours CC, CXX, AR, RANLIB, CROSS_COMPILE - and NOT LD, so there
# is no point exporting LD here; link selection comes only from RUSTFLAGS below.
# Straced on the full rucd build: 0 execve of gcc/cc1plus/collect2/ld.bfd, 26 of ld.wild.
export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"

# Bug 3: stop pkg-config handing yeslogic-fontconfig-sys a /usr/lib64 link path, which
# it turns into cargo:rerun-if-changed=/usr/lib64 and stalls mitts fingerprinting it.
SHIM_ROOT="${SHIM_ROOT:-$HOME/.local/share/milkv-titan-f45/shim}"
if [ ! -f "$SHIM_ROOT/pc/fontconfig.pc" ]; then
  echo "== shim missing, generating =="
  SHIM_ROOT="$SHIM_ROOT" bash "$HERE/../shim/make-pkgconfig-shim.sh" | tail -3
fi
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-$SHIM_ROOT/pc}"

LINKER_MODE="${LINKER:-wild}"
CACHE_MODE="${CACHE:-on}"

if [ "$LINKER_MODE" = mitts ]; then
  # Off-policy. This is the ONLY mode that uses gcc, so it needs an explicit override.
  if [ "${ALLOW_GCC:-}" != "1" ]; then
    cat >&2 <<'MSG'
LINKER=mitts is refused: it violates the no-gcc / no-GNU-ld policy for this board.

  mitts build --linker=mitts routes the link through the C compiler driver:
    rustc -> mitts -> gcc -> collect2 -> ld.bfd
  and it cannot be combined with -C linker=clang (mitts rejects that outright).

  To stay gcc-free AND still use the mitts linker, install the ld.mitts shim and use
  LINKER=mitts-link instead:
    bash milkv-titan-f45/shim/install-ld-mitts.sh
    LINKER=mitts-link bash milkv-titan-f45/build/build-rucd-mitts.sh

  To reproduce the gcc behaviour deliberately, re-run with ALLOW_GCC=1.
MSG
    exit 1
  fi
  echo "WARNING: ALLOW_GCC=1 - using the off-policy gcc path, recorded for evidence only."
  DEFAULT_RUSTFLAGS="-C opt-level=1 -Z threads=1"
else
  DEFAULT_RUSTFLAGS="-C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=wild"
fi
export RUSTFLAGS="${RUSTFLAGS:-$DEFAULT_RUSTFLAGS}"

export TMPDIR="${TMPDIR:-/mnt/rust-ramdisk/tmp}"
mkdir -p "$TMPDIR"

# Distinct target dir per mode so artifacts stay comparable and a cold run never
# reuses a warm directory (which would invalidate its own timing). cargo's target/ for
# plain builds is never touched.
if [ "$CACHE_MODE" = off ]; then
  DEFAULT_TARGET="$WORKSPACE/target-mitts-cold"
elif [ "$LINKER_MODE" = mitts ]; then
  DEFAULT_TARGET="$WORKSPACE/target-mitts-gcc-linker"
elif [ "$LINKER_MODE" = mitts-link ]; then
  DEFAULT_TARGET="$WORKSPACE/target-mitts-linker"
else
  DEFAULT_TARGET="$WORKSPACE/target-mitts"
fi
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$DEFAULT_TARGET}"
mkdir -p "$CARGO_TARGET_DIR"

# mitts cache belongs on NVMe, not the ramdisk (default is already correct).
export MITTS_CACHE_DIR="${MITTS_CACHE_DIR:-$HOME/.cache/mitts}"

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"

# Durable log so timings survive the session. Set LOG=/dev/null to skip.
LOG="${LOG:-$HOME/.local/share/milkv-titan-f45/logs/rucd-mitts-$(date +%Y%m%d-%H%M%S).log}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || LOG=/dev/null

cd "$WORKSPACE"

# Submodules must be present or the workspace will not resolve.
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

MITTS_EXTRA=()
[ "$CACHE_MODE" = off ] && MITTS_EXTRA+=(--no-cache)
# --linker=mitts is passed ONLY in the explicitly-allowed off-policy gcc mode. In
# mitts-link mode the mitts linker is reached via clang + -fuse-ld=mitts instead, which
# keeps gcc out of the process tree entirely.
if [ "$LINKER_MODE" = mitts ]; then
  MITTS_EXTRA+=(--linker=mitts)
fi
if [ "$LINKER_MODE" = mitts-link ]; then
  if [ ! -e "$HOME/.cargo/bin/ld.mitts" ]; then
    echo "ld.mitts not installed. Run: bash $HERE/../shim/install-ld-mitts.sh"
    exit 1
  fi
  DEFAULT_RUSTFLAGS="-C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=mitts -C link-arg=-Wl,--hash-style=sysv -C link-arg=-Wl,--build-id=none"
  export RUSTFLAGS="${RUSTFLAGS_OVERRIDE:-$DEFAULT_RUSTFLAGS}"
fi

echo "=== resolved build command ==="
echo "  workspace        $WORKSPACE"
echo "  target dir       $CARGO_TARGET_DIR"
echo "  PKG_CONFIG_PATH  $PKG_CONFIG_PATH"
echo "  RUSTFLAGS        $RUSTFLAGS"
echo "  cache dir        $MITTS_CACHE_DIR   (CACHE=$CACHE_MODE)"
echo "  linker mode      $LINKER_MODE"
echo "  log              $LOG"
echo
echo "  mitts build -v --release -j $JOBS -p $PACKAGE ${MITTS_EXTRA[*]-}"
echo

if [ "$LINKER_MODE" = mitts ]; then
  echo "  note: gcc driver + GNU ld. Off-policy; kept only to reproduce that behaviour."
fi
if [ "$LINKER_MODE" = mitts-link ]; then
  echo "  note: clang driver + mitts-link via -fuse-ld=mitts. No gcc, no GNU ld."
fi
[ "$CACHE_MODE" = off ] && echo "  note: --no-cache, this is a cold build."

if [ "${DRY_RUN:-}" = "1" ]; then
  echo "DRY_RUN=1: stopping before the build, nothing was compiled."
  exit 0
fi
echo

# -v keeps the rustc invocations and the linker report in the log. That report is the
# only reliable way to tell which linker really ran, which is how Bugs 1 and 3 were
# diagnosed and how the --linker=mitts fallback to gcc was caught. Keep it.
#
# Timing: `time` around the whole command gives wall clock. mitts also prints its own
# "completed in" figure, which excludes process startup and resolution. Record both,
# plus units compiled vs restored from cache, on one line. Without the cache counts the
# numbers are not comparable: a warm run of 24 compiled units and a cold run of 413 are
# different experiments.
START_EPOCH=$(date +%s)
START_ISO=$(date -Is)
set +e
time mitts build -v --release -j "$JOBS" -p "$PACKAGE" ${MITTS_EXTRA[@]+"${MITTS_EXTRA[@]}"} 2>&1 | tee -a "$LOG"
STATUS=${PIPESTATUS[0]}
set -e
END_EPOCH=$(date +%s)

# Enforce the no-gcc policy on every run rather than trusting the flags. If any gcc,
# cc1plus, collect2 or ld.bfd appears in the verbose log, say so loudly.
GCC_HITS=$(grep -cE '/(gcc|cc1|cc1plus|collect2|ld\.bfd)("| )' "$LOG" 2>/dev/null || true)
GCC_HITS=${GCC_HITS:-0}

WALL=$((END_EPOCH - START_EPOCH))
INTERNAL=$(grep -oE 'completed in [0-9.]+s' "$LOG" 2>/dev/null | tail -1)
STATS=$(grep -oE '[0-9]+ compiled, [0-9]+ from the cache' "$LOG" 2>/dev/null | tail -1)
LINKLINE=$(grep -oE 'linker: .*' "$LOG" 2>/dev/null | tail -1)

echo "TIMING start=$START_ISO wall=${WALL}s mitts_internal=[$INTERNAL] units=[$STATS] cache=$CACHE_MODE linker=$LINKER_MODE exit=$STATUS" \
  | tee -a "$LOG"
echo
echo "=== timing ==="
printf '  wall clock   : %ss\n' "$WALL"
printf '  mitts report : %s\n' "${INTERNAL:-n/a}"
printf '  cache state  : %s (CACHE=%s)\n' "${STATS:-n/a}" "$CACHE_MODE"
printf '  linker report: %s\n' "${LINKLINE:-n/a}"
printf '  gcc leakage  : %s matching line(s) in the log\n' "$GCC_HITS"
if [ "$GCC_HITS" -gt 0 ] && [ "$LINKER_MODE" != mitts ]; then
  echo "  POLICY VIOLATION: expected 0 gcc/GNU-ld invocations in $LINKER_MODE mode."
  grep -nE '/(gcc|cc1|cc1plus|collect2|ld\.bfd)("| )' "$LOG" | head -5
fi
printf '  log          : %s\n' "$LOG"

[ "$STATUS" -eq 0 ] || { echo "build failed with exit $STATUS"; exit "$STATUS"; }

BIN="$CARGO_TARGET_DIR/release/rucd-editor"
echo
echo "=== artifact ==="
if [ -x "$BIN" ]; then
  ls -la "$BIN"
  echo "runtime smoke:"
  timeout 10 "$BIN" 2>&1 | head -3 || echo "(no output within 10s)"
  echo "dynamic deps resolved: $(ldd "$BIN" 2>&1 | grep -c 'not found') missing"
else
  echo "expected binary not found: $BIN"; exit 1
fi
echo "done: $BIN"
