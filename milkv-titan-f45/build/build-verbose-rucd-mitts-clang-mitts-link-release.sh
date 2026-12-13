#!/bin/bash
# build-verbose-rucd-mitts-clang-mitts-link-release.sh
#
# mitts scheduler | clang compiler and link driver | mitts-link backend | stock release profile
#
# Production build routed through the mitts linker. No gcc, no GNU ld, no collect2.
# Same profile reasoning as the wild release script: no opt-level override, no codegen-units
# or lto overrides, no slint/mcp, headed default backend.
#
# Before shipping anything built this way, be aware of what mitts-link changes in the ELF.
# On the rucd binary it produced:
#   21 section headers            vs 41 for wild
#   no named .text/.rodata/.data/.bss, code and data merged into one R E LOAD segment
#   no .symtab, no .debug_*       vs 6 .debug_* sections for wild
#   no .note.gnu.build-id         forced by -Wl,--build-id=none, since mitts-link rejects it
#   no .comment
#   25,740,272 B                  vs 37,463,664 B for wild
# It runs correctly, and 183 dynamic symbols match the wild build, which is why libfontconfig
# resolves and the banner prints as expected. But a crash in the field is much harder to
# attribute without symbols or a build-id, and debuginfod-style symbol lookup cannot work.
# Use build-verbose-rucd-mitts-clang-wild-release.sh for artifacts meant to be supported.
set -euo pipefail

KITTIP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$KITTIP_DIR/../.." && pwd)}"

LINKER=mitts-link        # clang -fuse-ld=mitts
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
