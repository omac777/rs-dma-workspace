#!/bin/bash
# build-verbose-rucd-mitts-clang-mitts-link-debug.sh
#
# mitts scheduler | clang compiler and link driver | mitts-link backend | debug profile
#
# Debug-profile build of the rucd editor, NO slint/mcp and NO headless. Linked by
# mitts-link, so again: no gcc, no GNU ld, no collect2.
#
#   cargo -> mitts and wild -> mitts-link, both as requested.
#   `mitts build --linker=mitts` is deliberately not used: it conflicts with -C linker=clang
#   and otherwise substitutes gcc -> collect2 -> ld.bfd. Use -fuse-ld=mitts through clang.
#
# Headed on purpose. SLINT_BACKEND is left unset, so Slint picks the project default
# (Skia/FemtoVG via winit/Wayland), which honours transform-rotation. Setting it to
# headless would use the software renderer, whose rotate()/scale() are no-ops per Slint
# TODO #6068, flattening every rotated AssociationLine, MessageLabel and YellowDebugRect.
# See AGENTS.md. Needs a compositor: $XDG_RUNTIME_DIR/wayland-1 on this host.
#
# "debug" here means the fast-to-iterate profile (opt-level=1, codegen-units=32, no lto),
# not symbol availability. mitts-link emits no .symtab and no .debug_* sections, so gdb and
# objdump have very little to work with. For a debuggable binary use
# build-verbose-rucd-mitts-clang-wild-debug.sh. Measured section counts are printed after
# each build so this stays visible rather than folklore.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=mitts-link          # clang -fuse-ld=mitts
CC=clang
CXX=clang++
MODE=debug

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"
FEATURES=""                # no slint/mcp
RUSTFLAGS_BASE="-C opt-level=1 -Z threads=1"
MITTS_CONFIGS=("profile.release.codegen-units=32" "profile.release.lto=false")
# SLINT_BACKEND intentionally not set: headed project default.

cd "$WORKSPACE"
if [ ! -f "$WORKSPACE/rs-dma-uml-collab-diagram/Cargo.toml" ]; then
  echo "== submodules missing, initialising =="
  git submodule update --init --recursive
fi

# shellcheck source=_rucd-env.sh
. "$KITTIP_DIR/_rucd-env.sh"
run_mitts_build "$MODE"
