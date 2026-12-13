#!/bin/bash
# build-verbose-rucd-mitts-clang-wild-release.sh
#
# mitts scheduler | clang compiler and link driver | wild backend | stock release profile
#
# Production build of the rucd editor. Differences from the debug scripts are deliberate:
#   no -C opt-level=1     so the release profile's own opt-level=3 applies
#   no codegen-units=32   so the profile default applies
#   no lto=false override so the profile default applies
#   no slint/mcp          no embedded MCP server in a shipped binary
#   no SLINT_BACKEND      headed default, honouring transform-rotation
#
# RUSTFLAGS_BASE is only "-Z threads=1", which is not a codegen setting: nightly rustc with
# internal threading plus mitts' own job pool oversubscribes the 8 cores badly. If a script
# called release also carried -C opt-level=1, the last flag wins on the rustc command line
# and you would get an opt-level=1 binary labelled release. Hence it is absent here.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=wild              # clang -fuse-ld=wild
CC=clang
CXX=clang++
MODE=release

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"
FEATURES=""
RUSTFLAGS_BASE="-Z threads=1"
MITTS_CONFIGS=()

cd "$WORKSPACE"
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

# shellcheck source=_rucd-env.sh
. "$KITTIP_DIR/_rucd-env.sh"
run_mitts_build "$MODE"
