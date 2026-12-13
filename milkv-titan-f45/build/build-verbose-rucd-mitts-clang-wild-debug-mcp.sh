#!/bin/bash
# build-verbose-rucd-mitts-clang-wild-debug-mcp.sh
#
# mitts scheduler | clang compiler and link driver | wild backend | debug profile | slint/mcp
#
# This is the validated recipe on Milk-V Titan / Fedora 45. Same debug profile and the same
# slint/mcp feature as the mitts-link sibling, but wild keeps .symtab and named
# .text/.rodata/.data/.bss, so nm and objdump work on the result. Prefer this one
# for symbol-level work; prefer ...-clang-mitts-link-... when the point of the run is to
# exercise the mitts linker. For stepping through .rs source add DEBUGINFO=2, since the
# release profile this builds through defaults to debug = 0.
#
# Validated numbers for the no-mcp form of this recipe (target-mitts, warm cache):
#   516 units, 21 compiled / 495 from cache, mitts internal 117.53s, wall 118s,
#   linker line "clang ... with wild (Wild 0.11.0)", gcc leakage 0, 0 errors.
# A cold or mcp-enabled run differs a lot; the script always prints its own real numbers.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=wild              # clang -fuse-ld=wild
CC=clang
CXX=clang++
MODE=debug-mcp

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"
FEATURES="${FEATURES:-slint/mcp}"
RUSTFLAGS_BASE="-C opt-level=1 -Z threads=1"
MITTS_CONFIGS=("profile.release.codegen-units=32" "profile.release.lto=false")

# headless-skia, not bare headless: the selector splits on the first "-", so this is
# event loop headless + renderer skia. Bare headless falls back to renderer-software, whose
# rotate()/scale() are no-ops (Slint TODO #6068) and would flatten rotated diagram elements.
# Override for a headed pixel check with: SLINT_BACKEND= bash <this script>
export SLINT_BACKEND="${SLINT_BACKEND:-headless-skia}"
export SLINT_MCP_HOST="${SLINT_MCP_HOST:-127.0.0.1}"
export SLINT_MCP_PORT="${SLINT_MCP_PORT:-8080}"

cd "$WORKSPACE"
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

# shellcheck source=_rucd-env.sh
. "$KITTIP_DIR/_rucd-env.sh"
run_mitts_build "$MODE"
