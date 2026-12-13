#!/bin/bash
# build-verbose-rucd-mitts-clang-mitts-link-debug-mcp.sh
#
# mitts scheduler | clang compiler and link driver | mitts-link backend | debug profile | slint/mcp
#
# Verbose build of the rucd editor with the Slint embedded MCP server enabled, linked by
# mitts-link. No gcc, no GNU ld, no collect2 anywhere in the process tree.
#
# Equivalent to your cargo one-liner with two substitutions, both requested:
#   cargo  -> mitts          (with `+nightly`, which mitts validates: a bogus name errors)
#   wild   -> mitts-link     (via clang -fuse-ld=mitts, NOT via `mitts --linker=mitts`)
#
# Why not `mitts build --linker=mitts`: mitts rejects it together with -C linker=clang, and
# when nothing conflicts it silently links through gcc -> collect2 -> ld.bfd, which is off
# policy for this board. The -fuse-ld=mitts route reaches the same linker with no gcc.
#
# CAVEAT, because the name says debug: this means the fast-to-iterate profile, not
# gdb-friendly. mitts-link currently emits an ELF with no .symtab and no .debug_* sections
# and no named .text/.rodata/.data/.bss (21 section headers against 41 for wild), and
# --build-id=none is forced because mitts-link rejects --build-id. The binary runs and
# resolves libfontconfig.so.1 normally; objdump -d and nm just lose most of their use.
# For symbol-level work use build-verbose-rucd-mitts-clang-wild-debug-mcp.sh.
# This script prints the measured section layout after every build so the caveat is never
# a surprise.
#
# SLINT_BACKEND=headless-skia, your original value. It is NOT bare "headless": the backend
# selector splits the string on the first "-" (internal/backends/selector/lib.rs), giving
# event loop "headless" and renderer "skia". That matters, because slint/mcp pulls in
# renderer-software whose rotate()/scale() are no-ops (Slint TODO #6068) and would flatten
# every rotated AssociationLine, MessageLabel and YellowDebugRect, collapsing the A-B-C
# diagram into horizontal bars. Forcing the -skia renderer is what avoids that. AGENTS.md
# still prefers a headed run for pixel checks; override per invocation with:
#   SLINT_BACKEND= bash build-verbose-rucd-mitts-clang-mitts-link-debug-mcp.sh
#
# This only builds. To start the server and drive the UI: bash ../../launch-mcp-headless.sh
#
# Shared env, link args, timing and gcc-leakage checks live in _rucd-env.sh. The name
# cannot drift from what ran: that file greps the verbose log and fails loudly if the
# observed linker disagrees with LINKER below.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=mitts-link          # clang -fuse-ld=mitts
CC=clang                   # C/C++ compiler and link driver
CXX=clang++
MODE=debug-mcp

PACKAGE="${PACKAGE:-rs-dma-uml-collab-diagram}"
JOBS="${JOBS:-8}"
FEATURES="${FEATURES:-slint/mcp}"   # never add mcp to [features] in Cargo.toml
RUSTFLAGS_BASE="-C opt-level=1 -Z threads=1"
MITTS_CONFIGS=("profile.release.codegen-units=32" "profile.release.lto=false")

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
