#!/bin/bash
# Shared environment for the build-rucd-* scripts. Sourced, never executed directly.
#
# NAMING CONVENTION (this is the anti-fog rule)
# ---------------------------------------------
#   build-verbose-rucd-<scheduler>-<compiler>-<linker>-<mode>.sh
#
#   verbose      the build runs `mitts ... build -v`. It is in the name on purpose: the
#                verbose log is the only evidence of which linker really ran, and a
#                silent gcc/bfd substitution went unnoticed for a whole build before.
#   scheduler    mitts       always mitts in this kit; no cargo variants are shipped
#   compiler     clang       the C/C++ compiler and the link DRIVER rustc invokes. Only
#                            clang is supported: the no-gcc policy for this board means no
#                            gcc-named script exists, so there is nothing to mislabel.
#   linker       wild|mitts-link
#                wild         clang -fuse-ld=wild   -> validated default, debuggable
#                mitts-link   clang -fuse-ld=mitts  -> no gcc, loses .symtab/.debug_*
#   mode         debug | debug-mcp | release
#                debug        opt-level=1, codegen-units=32, lto=false: fast to link,
#                             symbol-rich, meant for gdb and for iterating
#                debug-mcp    debug plus --features slint/mcp and the embedded MCP server
#                release      stock release profile, no codegen or lto overrides
#
# The name states the whole toolchain, so `ls build-verbose-rucd-*` answers "which script
# uses what" without opening anything, and each script also prints its triple and then
# checks the log to prove the name was not a lie.
#
# Requires KITTIP_DIR, WORKSPACE, LINKER, RUSTFLAGS_BASE and MODE from the caller.
# RUSTFLAGS_BASE deliberately comes from the caller: the debug modes force -C opt-level=1,
# which overrides whatever the release profile asks for, so a "release" script must not
# inherit it or it would silently build an opt-level=1 binary and call it release.

# Capture which script sourced us, at top level, where BASH_SOURCE[1] is that script. This
# must not be done inside run_mitts_build: there the array describes the function call
# stack, not the entry point. Left overridable rather than readonly so report_artifact can be
# unit-tested against a stand-in artifact; the build scripts do not set it.
if [ -z "${SCRIPT_TAG:-}" ]; then
  SCRIPT_TAG="$(basename "${BASH_SOURCE[1]:-unknown}" .sh)"
fi

# --- toolchain and compiler ---------------------------------------------------------
export RUSTUP_TOOLCHAIN="${TOOLCHAIN:-nightly}"
export PATH="$HOME/.cargo/bin:$PATH"
# CC/CXX come from the calling script and are required, so the compiler named in the file
# name is the compiler that runs. No :- default here; a silent fallback would let a
# clang-named script end up building with something else. The cc crate (used by -sys build
# scripts) honours CC, CXX, AR, RANLIB and CROSS_COMPILE, but not LD, so the link backend
# comes from RUSTFLAGS rather than an LD export.
: "${CC:?CC must be set by the calling script}"
: "${CXX:?CXX must be set by the calling script}"
export CC CXX

# Slint element introspection and the MCP tools need compiler-side debug info.
export SLINT_EMIT_DEBUG_INFO="${SLINT_EMIT_DEBUG_INFO:-1}"
# Nightly rustc internal threading plus mitts' own job pool oversubscribes 8 cores.
export RUST_MIN_STACK="${RUST_MIN_STACK:-16777216}"

# Skia / bindgen, kept verbatim from the known-good recipe.
export CLANGCC="${CLANGCC:-clang}"
export CLANGCXX="${CLANGCXX:-clang++}"
export SKIA_USE_SYSTEM_LIBS="${SKIA_USE_SYSTEM_LIBS:-1}"
export SKIA_SRC_DIR="${SKIA_SRC_DIR:-/home/fedora/skia}"
export SKIA_GN_COMMAND="${SKIA_GN_COMMAND:-/usr/bin/gn}"
export SKIA_NINJA_COMMAND="${SKIA_NINJA_COMMAND:-/usr/bin/ninja}"
export SKIA_GN_ARGS="${SKIA_GN_ARGS:-extra_cflags_cc=[\"-I/usr/include/c++/16\",\"-I/usr/include/c++/16/riscv64-redhat-linux\",\"--target=riscv64-redhat-linux\"]}"
export BINDGEN_EXTRA_CLANG_ARGS="${BINDGEN_EXTRA_CLANG_ARGS:--std=c++20 -Wno-invalid-constexpr -I/usr/include/c++/16 -I/usr/include/c++/16/riscv64-redhat-linux}"

# --- Bug 3: persistent pkg-config shim ---------------------------------------------
# yeslogic-fontconfig-sys turns a /usr/lib64 link path into
# cargo:rerun-if-changed=/usr/lib64, which makes mitts re-fingerprint that directory
# forever. The shim rewrites .pc files so only -L disappears, not libdir (glib needs the
# include path). Persistent location, survives reboot, unlike the old tmpfs version.
SHIM_ROOT="${SHIM_ROOT:-$HOME/.local/share/milkv-titan-f45/shim}"
if [ ! -f "$SHIM_ROOT/pc/fontconfig.pc" ]; then
  echo "== generating pkg-config shim =="
  SHIM_ROOT="$SHIM_ROOT" bash "$KITTIP_DIR/../shim/make-pkgconfig-shim.sh" | tail -3
fi
export PKG_CONFIG_PATH="$SHIM_ROOT/pc"

# --- Bug 1 scope note ---------------------------------------------------------------
# The euclid/serde patch is NOT applied in any rucd script. rucd-editor's i-slint-common
# compilation never enables the serde feature, so the missing Serialize bound is not
# reachable. Only build-verbose-slint-mitts-clang-wild-debug.sh (slint-compiler /
# slint-lsp) needs it.

# --- the linker ---------------------------------------------------------------------
# Only two linkers are supported here, both gcc-free, and every script names its choice in
# the file name. There is deliberately no script for the gcc + ld.bfd path: `mitts build
# --linker=mitts` is rejected together with -C linker=clang and otherwise silently
# substitutes gcc -> collect2 -> ld.bfd. If that behaviour ever needs re-demonstrating for
# upstream, run it by hand as recorded in ../mitts-bug-report.md; it is not a recipe.
LINKER="${LINKER:?LINKER must be set by the calling script (wild or mitts-link)}"
MITTS_LINKER_FLAG=""

if [ "$LINKER" = mitts-link ]; then
  if [ ! -e "$HOME/.cargo/bin/ld.mitts" ]; then
    echo "ERROR: ~/.cargo/bin/ld.mitts is missing, so clang cannot resolve -fuse-ld=mitts.
  install:  bash $KITTIP_DIR/../shim/install-ld-mitts.sh
  fallback: run the ...-clang-wild script instead"
    exit 1
  fi
  # Both extra flags are forced by mitts-link errors, not preference: it implements only
  # SysV .hash, and it rejects --build-id outright.
  LD_ARGS="-C linker=clang -C link-arg=-fuse-ld=mitts -C link-arg=-Wl,--hash-style=sysv -C link-arg=-Wl,--build-id=none"
elif [ "$LINKER" = wild ]; then
  LD_ARGS="-C linker=clang -C link-arg=-fuse-ld=wild"
else
  echo "unknown LINKER=$LINKER (want wild or mitts-link)"; exit 1
fi

# --- runner ------------------------------------------------------------------------
# $1 = mode label (also the target dir and log name suffix), rest = extra mitts args
run_mitts_build() {
  local mode="$1"; shift
  # Log name is the script name, so a log always maps back to the recipe that wrote it.
  local tag="${SCRIPT_TAG}-${RUSTUP_TOOLCHAIN}"

  # Cache dir on NVMe, not tmpfs. Target dir names carry the whole triple so two
  # different linkers can never overwrite each other's artifact silently.
  export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$WORKSPACE/target-mitts-${CC}-${LINKER}-${mode}}"
  export TMPDIR="${TMPDIR:-/mnt/rust-ramdisk/tmp}"
  export MITTS_CACHE_DIR="${MITTS_CACHE_DIR:-$HOME/.cache/mitts}"
  mkdir -p "$CARGO_TARGET_DIR" "$TMPDIR"

  # Guard before use: an unset RUSTFLAGS_BASE would silently produce a RUSTFLAGS carrying
  # only the link args, which would label a -C opt-level default build "debug" or leave a
  # release run with no way to tell the two apart.
  [ -n "${RUSTFLAGS_BASE:-}" ] || { echo "ERROR: RUSTFLAGS_BASE must be set by the calling script (use '-Z threads=1' for a true release, add '-C opt-level=1' for debug)"; exit 1; }
  # DEBUGINFO=1|2 appends -C debuginfo=N so a run can be made gdb-steppable without
  # renaming the script (the name's "debug" means the fast profile, see the mode table in
  # the README). Leaving it unset keeps the validated default, which inherits the release
  # profile's debug=0 and therefore has symbol names but no Rust line tables.
  local di_args=""
  if [ -n "${DEBUGINFO:-}" ]; then
    case "$DEBUGINFO" in
      0|1|2) di_args="-C debuginfo=$DEBUGINFO" ;;
      *) echo "ERROR: DEBUGINFO must be 0, 1 or 2 (got $DEBUGINFO)"; exit 1 ;;
    esac
  fi
  export RUSTFLAGS="${RUSTFLAGS_OVERRIDE:-${RUSTFLAGS_BASE}${di_args:+ $di_args} $LD_ARGS}"

  local log="$HOME/.local/share/milkv-titan-f45/logs/${tag}-$(date +%Y%m%d-%H%M%S).log"
  mkdir -p "$(dirname "$log")" 2>/dev/null || log=/dev/null

  echo "=== resolved build command ==="
  echo "  scheduler        mitts +$RUSTUP_TOOLCHAIN"
  echo "  compiler/driver  $CC / $CXX"
  echo "  linker backend   $LINKER"
  echo "  RUSTFLAGS        $RUSTFLAGS"
  echo "  workspace        $WORKSPACE"
  echo "  package          $PACKAGE  features: ${FEATURES:-(none)}"
  echo "  target dir       $CARGO_TARGET_DIR"
  echo "  cache dir        $MITTS_CACHE_DIR"
  echo "  PKG_CONFIG_PATH  $PKG_CONFIG_PATH"
  echo "  SLINT_BACKEND    ${SLINT_BACKEND:-<unset: project default, headed Skia>}"
  echo "  log              $log"
  echo
  printf '  mitts +%s build -v --release -j %s -p %s' "$RUSTUP_TOOLCHAIN" "${JOBS:-8}" "$PACKAGE"
  [ -n "${MITTS_LINKER_FLAG:-}" ] && printf ' %s' "$MITTS_LINKER_FLAG"
  [ -n "${FEATURES:-}" ] && printf ' --features %s' "$FEATURES"
  for c in ${MITTS_CONFIGS[@]+"${MITTS_CONFIGS[@]}"}; do printf " --config '%s'" "$c"; done
  for a in "$@"; do printf ' %s' "$a"; done
  echo
  # State what the profile actually is, derived from the caller's own settings rather than
  # from a hardcoded string, so a "release" label can never hide an opt-level=1 build.
  local profile_note
  if [ -n "${MITTS_CONFIGS[*]:-}" ]; then
    profile_note="overridden: ${MITTS_CONFIGS[*]}"
  else
    profile_note="stock release profile (no --config overrides)"
  fi
  local opt_note="default from profile"
  case "$RUSTFLAGS_BASE" in *opt-level*) opt_note="forced by RUSTFLAGS_BASE" ;; esac
  echo "  opt-level      $opt_note | codegen/lto $profile_note"
  echo "  verbose        build -v is always passed; the log is the linker evidence"
  [ "$LINKER" = mitts-link ] && echo "  note: mitts-link emits no .symtab/.debug_*, so gdb/objdump are limited"

  if [ "${DRY_RUN:-}" = "1" ]; then
    echo "DRY_RUN=1: stopping before the build, nothing was compiled."
    return 0
  fi

  local start_epoch; start_epoch=$(date +%s)
  local start_iso; start_iso=$(date -Is)
  local -a extra=()
  [ -n "${FEATURES:-}" ] && extra+=(--features "$FEATURES")
  [ -n "${MITTS_LINKER_FLAG:-}" ] && extra+=("$MITTS_LINKER_FLAG")
  for c in ${MITTS_CONFIGS[@]+"${MITTS_CONFIGS[@]}"}; do extra+=(--config "$c"); done
  extra+=("$@")

  set +e
  time mitts "+$RUSTUP_TOOLCHAIN" build -v --release -j "${JOBS:-8}" -p "$PACKAGE" ${extra[@]+"${extra[@]}"} 2>&1 | tee "$log"
  local status=${PIPESTATUS[0]}
  set -e
  local wall=$(( $(date +%s) - start_epoch ))

  # Verify the policy from the log instead of trusting the flags we set: that is how the
  # silent gcc/bfd substitution under --linker=mitts was caught in the first place.
  local gcc internal units linkline errs
  gcc=$(grep -cE '/(gcc|cc1|cc1plus|collect2|ld\.bfd|ld\.gnu)("| )' "$log" 2>/dev/null || true)
  gcc=${gcc:-0}
  internal=$(grep -oE 'completed in [0-9.]+s' "$log" 2>/dev/null | tail -1)
  units=$(grep -oE '[0-9]+ compiled, [0-9]+ from the cache' "$log" 2>/dev/null | tail -1)
  linkline=$(grep -oE 'linker: .*' "$log" 2>/dev/null | tail -1)
  errs=$(grep -cE '^error' "$log" 2>/dev/null || true); errs=${errs:-0}

  echo "TIMING script=$tag start=$start_iso wall=${wall}s mitts_internal=[$internal] units=[$units] linker=$LINKER features=${FEATURES:-none} errors=$errs exit=$status" \
    | tee -a "$log"
  echo
  echo "=== timing ==="
  printf '  wall clock   : %ss\n' "$wall"
  printf '  mitts report : %s\n' "${internal:-n/a}"
  printf '  cache state  : %s\n' "${units:-n/a}"
  printf '  linker report: %s\n' "${linkline:-n/a}"
  printf '  errors       : %s\n' "$errs"
  printf '  gcc leakage  : %s (want 0)\n' "$gcc"
  if [ "$gcc" -gt 0 ]; then
    echo "  POLICY VIOLATION: gcc or GNU ld appeared despite the script name saying $LINKER."
    grep -nE '/(gcc|cc1|cc1plus|collect2|ld\.bfd|ld\.gnu)("| )' "$log" | head -5
  fi
  printf '  log          : %s\n' "$log"
  [ "$status" -eq 0 ] || { echo "build failed with exit $status (log: $log)"; return "$status"; }

  local bin="$CARGO_TARGET_DIR/release/rucd-editor"
  report_artifact "$bin" "$mode" "$log" "$wall" "$status"
}

# Inspect and rename the produced binary. Split out from run_mitts_build so it can be
# exercised against a stand-in artifact without a full build, which is the only practical
# way to debug this block: a real build costs about fifteen minutes per attempt.
#
# internal, units, gcc and errs are locals of run_mitts_build, visible here through bash
# dynamic scope. They still need :- defaults so a direct call from the test harness does
# not trip set -u.
# $1 = binary path, $2 = mode, $3 = log, $4 = wall seconds, $5 = build exit status
report_artifact() {
  local bin="$1" mode="$2" log="$3" wall="$4" status="$5"
  [ "$status" -eq 0 ] || return 1
  # Read back the opt-level actually passed to rustc. A release-named script that somehow
  # carried -C opt-level=1 would show up here instead of being trusted from the label.
  local optlvl
  optlvl=$(grep -oE -- '-C opt-level=[0-9a-z]+' "$log" 2>/dev/null | sort -u | tr '\n' ' ')
  echo
  echo "=== artifact ==="
  printf '  opt-levels in log : %s\n' "${optlvl:-none (profile default)}"
  [ -x "$bin" ] || { echo "expected binary not found: $bin"; return 1; }
  ls -la "$bin"

  # Name the binary after the recipe that produced it, so provenance travels with the
  # artifact instead of living only in the target dir name. Derived from the bin path rather
  # than CARGO_TARGET_DIR so the function works wherever the artifact actually is. Hardlink,
  # not copy: same bytes, zero extra disk. ln -f replaces an existing link, so no rm is
  # needed and there is no delete-then-fail window. Re-running a recipe refreshes it.
  local bindir
  bindir="$(dirname "$bin")"
  local named="$bindir/rucd-editor.$SCRIPT_TAG"
  if ln -f "$bin" "$named" 2>/dev/null; then
    echo "  named for recipe  : $(basename "$named")  (hardlink, same inode)"
  else
    cp -f "$bin" "$named" && echo "  named for recipe  : $(basename "$named")  (copy, cross-device?)"
  fi
  # Sidecar with the full command, so a binary found months later can still be reproduced.
  cat > "$named.provenance.txt" <<PROV
script      : ${SCRIPT_TAG:-unknown}.sh
scheduler   : mitts +${RUSTUP_TOOLCHAIN:-unknown}
compiler    : ${CC:-unknown} / ${CXX:-unknown}
linker      : ${LINKER:-unknown}
mode        : ${mode:-unknown}
package     : ${PACKAGE:-rs-dma-uml-collab-diagram}
features    : ${FEATURES:-none}
RUSTFLAGS   : ${RUSTFLAGS:-none}
config      : ${MITTS_CONFIGS[*]:-none}
artifact dir: $bindir
binary      : $bin
bin size    : $(stat -c %s "$bin") bytes
wall        : ${wall:-0}s
mitts report: ${internal:-n/a}
units       : ${units:-n/a}
gcc leakage : ${gcc:-0}
errors      : ${errs:-0}
dry run     : ${DRY_RUN:-no}
cache dir   : ${MITTS_CACHE_DIR:-$HOME/.cache/mitts}
log         : ${log:-/dev/null}
host        : $(uname -a)
date        : $(date -Is)
PROV
  echo "  provenance      : $(basename "$named").provenance.txt"
  printf '  sections     : %s\n' "$(readelf -S -W "$bin" 2>/dev/null | grep -oE 'There are [0-9]+ section headers' | head -1)"
  printf '  named .text  : %s\n' "$(readelf -S -W "$bin" 2>/dev/null | grep -cE '\] \.text ')"
  printf '  .symtab      : %s\n' "$(readelf -S -W "$bin" 2>/dev/null | grep -cE '\] \.symtab ')"
  printf '  .debug_*     : %s\n' "$(readelf -S -W "$bin" 2>/dev/null | grep -c '\.debug_')"
  printf '  build-id     : %s\n' "$(readelf -n "$bin" 2>/dev/null | grep -c 'Build ID')"
  printf '  missing deps : %s\n' "$(ldd "$bin" 2>&1 | grep -c 'not found')"
  # "debug" in the script name is about iteration speed, and .debug_* sections can come
  # from skia/slint C++ objects rather than Rust. Measure what gdb can actually use:
  # line tables and Rust unit DIEs. A -C debuginfo=0 build has neither even when
  # .debug_info is present.
  local nm_count rs_dies line_secs
  nm_count=$(nm "$bin" 2>/dev/null | wc -l)
  rs_dies=$(readelf --debug-dump=info "$bin" 2>/dev/null | grep -cE 'DW_AT_name.*\.rs')
  line_secs=$(readelf -S -W "$bin" 2>/dev/null | grep -c '\.debug_line')
  printf '  nm symbols   : %s\n' "$nm_count"
  printf '  rust .rs DIEs: %s\n' "$rs_dies"
  printf '  DWARF line   : %s\n' "$line_secs"
  if [ "$rs_dies" = 0 ]; then
    echo "  note: no Rust line info (-C debuginfo=0); stepping through .rs source will not work."
    echo "        for source-level gdb add DEBUGINFO=1 or 2; for symbol names also need a"
    echo "        linker that keeps .symtab (wild does, mitts-link currently does not)."
  fi
  # Compare against the other linker's artifact for the same mode when it exists, so the
  # cost of each linker is stated as a measured delta rather than a recollection.
  local other_bin=""
  case "$LINKER" in
    wild) other_bin="$WORKSPACE/target-mitts-clang-mitts-link-$mode/release/rucd-editor" ;;
    mitts-link) other_bin="$WORKSPACE/target-mitts-clang-wild-$mode/release/rucd-editor" ;;
  esac
  if [ -n "$other_bin" ] && [ -x "$other_bin" ]; then
    local other_tag
    other_tag=$(basename "$(dirname "$(dirname "$other_bin")")")
    printf '  vs %-34s %s\n' "$other_tag:" "$(ls -l "$other_bin" | awk '{print $5" B"}')"
    printf '    sections %s | .symtab %s | .debug_* %s\n' \
      "$(readelf -S -W "$other_bin" 2>/dev/null | grep -oE '[0-9]+ section headers' | head -1)" \
      "$(readelf -S -W "$other_bin" 2>/dev/null | grep -cE '\] \.symtab ')" \
      "$(readelf -S -W "$other_bin" 2>/dev/null | grep -c '\.debug_')"
  fi
  if [ "$LINKER" = mitts-link ] && [ "$(readelf -S -W "$bin" | grep -cE '\] \.symtab ')" = 0 ]; then
    echo "  note: no .symtab/.debug_* -> nm/objdump lose most of their use here."
    echo "        For symbol-level work use the ...-clang-wild script, and add DEBUGINFO=2"
    echo "        if you also need Rust line info (neither linker supplies it by default)."
  fi
  echo "  runtime smoke:"
  timeout 10 "$bin" 2>&1 | head -3 || echo "  (no output within 10s)"
  echo "done: $bin"
}
