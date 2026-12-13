#!/bin/bash
# build-verbose-rucd-mitts-clang-wild-debug.sh
#
# mitts scheduler | clang compiler and link driver | wild backend | debug profile | no mcp
#
# Day-to-day build of the rucd editor. No slint/mcp, no headless, and nothing patched in the
# project: this exact combination is the one confirmed to build the real workspace clean with
# zero source changes, only the Bug 3 pkg-config shim in the environment.
#
# Headed on purpose: SLINT_BACKEND is unset so Slint picks the project default (Skia/FemtoVG),
# which honours transform-rotation. AGENTS.md forbids headless for pixel checks because the
# software renderer's rotate()/scale() are no-ops (Slint TODO #6068).
#
# wild keeps .symtab, so nm and objdump work and the linker retains any .debug_* the C/C++
# deps emitted. Rust source-level stepping needs DEBUGINFO=1|2: this builds through the
# release profile, whose debug default is 0. The mitts-link siblings are for exercising
# that linker.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=wild              # clang -fuse-ld=wild
CC=clang
CXX=clang++
MODE=debug

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"
FEATURES=""
RUSTFLAGS_BASE="-C opt-level=1 -Z threads=1"
MITTS_CONFIGS=("profile.release.codegen-units=32" "profile.release.lto=false")
# SLINT_BACKEND intentionally unset: headed project default.

cd "$WORKSPACE"
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

# shellcheck source=_rucd-env.sh
. "$KITTIP_DIR/_rucd-env.sh"
run_mitts_build "$MODE"
