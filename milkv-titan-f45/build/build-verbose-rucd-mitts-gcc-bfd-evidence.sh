#!/bin/bash
# build-verbose-rucd-mitts-gcc-bfd-evidence.sh
#
# ARCHIVED ARTIFACT. NOT A RECIPE. DO NOT USE FOR BUILDS.
#
# Kept only as a record of how the off-policy path was reproduced while filing
# ../mitts-bug-report.md. It is deliberately non-functional by default and it is not wired
# into _rucd-env.sh, which supports only wild and mitts-link. Nothing in this kit builds
# with gcc or the GNU linker.
#
# What it documents
# -----------------
# `mitts build --linker=mitts` was expected to link with mitts-link. On this host it
# silently substituted the system gcc driver and bfd instead:
#
#   linker: /usr/lib64/ccache/gcc (gcc (GCC) 16.2.1 20260819 (Red Hat 16.2.1-2)) with bfd (mitts-link 0.1.0)
#   linker: cc (cc (GCC) 16.2.1 20260819 (Red Hat 16.2.1-2))
#
# Two further findings, both reproducible:
#   1. `--linker=mitts` conflicts with `-C linker=clang` and aborts before planning:
#        x --linker=mitts conflicts with the rustc linker option `linker=clang`
#      so the flag that would keep clang in the loop is exactly the flag that gets rejected.
#   2. The resulting ELF is much harder to debug than the clang + wild one:
#        21 section headers vs 41, no named .text/.rodata/.data/.bss, no .symtab,
#        no .debug_* (wild has 6), no .note.gnu.build-id, no .comment,
#        25,740,272 B vs 37,463,664 B. It still runs correctly and still resolves
#        libfontconfig.so.1 (183 dynamic symbols match the wild build), so the cost is
#        debuggability rather than correctness.
#   3. mitts help scopes --linker=mitts to "native Linux x86-64 or Apple Silicon
#      executables", while this host is riscv64, so riscv64 support looks incidental.
#
# Timing recorded for it, and the caveat that goes with it:
#   814.72s, 435 compiled / 151 cached, 0 errors
# The apparently faster comparison against the clang + wild run (898.93s, 479 compiled /
# 107 cached) is NOT a mitts-link speed win: that run inherited a partially warm cache, so
# the unit counts differ and the two are not the same experiment.
#
# The exact command, if upstream ever needs the behaviour demonstrated again
# --------------------------------------------------------------------------
#   RUSTFLAGS="-C opt-level=1 -Z threads=1" \
#   mitts build -v --release -j 8 -p rs-dma-uml-collab-diagram --linker=mitts
#
# Note no -C linker and no -C link-arg appear there: adding them is what triggers the
# conflict in finding 1, which is how the gcc substitution was reached in the first place.
# That is also why this path cannot be made gcc-free. To exercise the mitts linker without
# gcc, use build-verbose-rucd-mitts-clang-mitts-link-<mode>.sh, which reaches the same
# linker through clang via the ld.mitts convention.
#
# The binary from this experiment is preserved at
#   target-mitts-gcc-linker/release/rucd-editor
set -euo pipefail

cat >&2 <<'MSG'
This script is an archived evidence record, not a build recipe.

It is disabled on purpose: it would build with gcc and the GNU linker, both of which are
excluded by the toolchain policy for Milk-V Titan / Fedora 45. Read the comments in this
file for the recorded evidence and the exact command that produced it.

For real builds use one of:
  build-verbose-rucd-mitts-clang-wild-debug.sh           validated default, keeps symbols
  build-verbose-rucd-mitts-clang-wild-debug-mcp.sh       ... plus --features slint/mcp
  build-verbose-rucd-mitts-clang-wild-release.sh         stock release profile
  build-verbose-rucd-mitts-clang-mitts-link-*.sh         mitts linker via clang, no gcc
MSG
exit 64  # EX_USAGE: deliberately refused
