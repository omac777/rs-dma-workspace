#!/bin/bash
# Harness for the artifact block in _rucd-env.sh, so naming/provenance/inspection bugs are
# caught in seconds instead of after a fifteen-minute build. Not a build script.
#
#   bash test-artifact-report.sh
#
# It hardlinks a real ELF into a scratch target dir, then calls report_artifact directly and
# checks the outputs the naming convention promises.
set -uo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

# LINKER is exercised both ways, because the comparison and the no-symtab note depend on it.
for LINKER in wild mitts-link; do
  CC=clang
  CXX=clang++
  RUSTFLAGS_BASE="-C opt-level=1 -Z threads=1"
  MODE=debug
  MITTS_CONFIGS=("profile.release.codegen-units=32" "profile.release.lto=false")
  FEATURES=""
  # Injected so the produced name proves the convention, not so the harness fakes a build.
  SCRIPT_TAG="build-verbose-rucd-mitts-clang-$LINKER-debug"
  . "$KITTIP_DIR/_rucd-env.sh"

  SCRATCH="$JCODE_SCRATCH_DIR/artifact-test-$LINKER"
  mkdir -p "$SCRATCH/release"
  BIN="$SCRATCH/release/rucd-editor"
  # Stage a real rucd-editor ELF (not /bin/true) so readelf/ldd/nm and the section-count
  # logic run against the layout they will see in a real build. cp, not ln: the scratch dir
  # and the workspace can be different filesystems, and a cross-device hardlink fails.
  SRC=""
  for cand in "$WORKSPACE"/target-mitts*/release/rucd-editor; do
    [ -x "$cand" ] && { SRC="$cand"; break; }
  done
  [ -n "$SRC" ] || { echo "FAIL no sample rucd-editor binary found to test against"; continue; }
  cp -f "$SRC" "$BIN"
  chmod +x "$BIN"

  echo "################ LINKER=$LINKER (sample: $(basename $(dirname $(dirname "$SRC")))) ################"
  report_artifact "$BIN" debug /dev/null 42 0
  echo "=== assertions ==="
  NAMED="$SCRATCH/release/rucd-editor.$SCRIPT_TAG"
  PROV="$NAMED.provenance.txt"
  [ -x "$NAMED" ] && echo "PASS named binary exists: $(basename "$NAMED")" || echo "FAIL named binary missing"
  BI=$(stat -c %i "$BIN" 2>/dev/null); NI=$(stat -c %i "$NAMED" 2>/dev/null)
  if [ -n "$BI" ] && [ -n "$NI" ] && [ "$BI" = "$NI" ]; then
    echo "PASS hardlink, same inode (long name costs no disk)"
  else
    echo "FAIL not a hardlink (bin=$BI named=$NI)"
  fi
  [ -s "$PROV" ] && echo "PASS provenance sidecar exists and is non-empty" || echo "FAIL no sidecar"
  for key in script scheduler compiler linker mode package features RUSTFLAGS config \
             'artifact dir' binary 'bin size' wall 'mitts report' units 'gcc leakage' errors \
             'dry run' 'cache dir' log host date; do
    grep -qE "^$(printf %s "$key" | sed 's/[][\.*^$()+?{}|]/\\&/g')[ :]" "$PROV" 2>/dev/null || echo "FAIL sidecar missing field: $key"
  done
  grep -q "^linker      : $LINKER$" "$PROV" 2>/dev/null \
    && echo "PASS sidecar records the linker the script name claims" || echo "FAIL sidecar linker mismatch"
  grep -q "^script      : $SCRIPT_TAG.sh$" "$PROV" 2>/dev/null \
    && echo "PASS sidecar records the recipe name" || echo "FAIL sidecar script mismatch"
  grep -q "^RUSTFLAGS   : .*fuse-ld=$LINKER\|^RUSTFLAGS   : .*fuse-ld=wild$" "$PROV" 2>/dev/null \
    || echo "note: RUSTFLAGS line does not contain the expected -fuse-ld (test injects no real link)"
  echo
done
echo "note: the sample binary was produced by a pre-convention build, so its section counts"
echo "reflect that linker. This harness checks naming, hardlinking, the sidecar and control"
echo "flow; the real ELF numbers come from actual build runs."
