#!/bin/bash
# Install an `ld.mitts` shim so clang can drive mitts-link with no gcc in the chain.
# Milk-V Titan / Fedora 45 riscv64. See ../README.md.
#
# Background
#   `mitts build --linker=mitts` is not usable with clang: mitts rejects it outright
#   ("--linker=mitts conflicts with the rustc linker option `linker=clang`") and when it
#   does run it goes rustc -> gcc -> collect2 -> ld.bfd. If the goal is to avoid gcc,
#   that flag is the wrong tool.
#
#   mitts-link itself is an ordinary linker binary and clang can invoke it directly via
#   the standard -fuse-ld=<name> convention, which resolves a file named ld.<name>.
#   wild already works this way on this host, as ~/.cargo/bin/ld.wild -> wild.
#   This script creates the equivalent for mitts-link.
#
#   Two rustc link flags must be overridden, because rustc's defaults are rejected by
#   mitts-link with a hard error, not a warning:
#     --hash-style   -> mitts-link: only --hash-style=sysv is supported
#     --build-id     -> mitts-link: only --build-id=none is supported
#   So a usable recipe needs both:
#     -C link-arg=-Wl,--hash-style=sysv -C link-arg=-Wl,--build-id=none
#   The directory holding ld.mitts must be on clang's PATH, or clang reports
#   "invalid linker name in argument '-fuse-ld=mitts'". Default LINK_DIR is ~/.cargo/bin,
#   which is on PATH and is where ld.wild already lives. Alternatively keep the file
#   somewhere else and add -C link-arg=-B -C link-arg=<dir>.
#   The build-id flag means no .note.gnu.build-id, so debuginfod and build-id based
#   symbol servers cannot resolve these binaries. Fine for release artifacts, bad if you
#   rely on symbol server lookups.
#
# Usage
#   bash install-ld-mitts.sh          # creates the symlink
#   bash install-ld-mitts.sh --check  # report only
set -euo pipefail

BIN_DIR="${BIN_DIR:-$HOME/.cargo/bin}"
# Where to put the ld.mitts symlink. Must be on PATH for clang to resolve it, unless you
# also pass -C link-arg=-B -C link-arg=<dir>.
LINK_DIR="${LINK_DIR:-$BIN_DIR}"
# Locate the real mitts-link binary wherever it was installed.
MITTS_LINK="${MITTS_LINK:-$(command -v mitts-link || true)}"
[ -n "$MITTS_LINK" ] || MITTS_LINK="$BIN_DIR/mitts-link"
LINK="$LINK_DIR/ld.mitts"

if [ ! -x "$MITTS_LINK" ]; then
  echo "mitts-link not found (looked at: $MITTS_LINK, and PATH)"
  echo "install mitts first, or set MITTS_LINK=/path/to/mitts-link"
  exit 1
fi
mkdir -p "$LINK_DIR"

if [ "${1:-}" = "--check" ]; then
  if [ -e "$LINK" ]; then echo "present: $LINK -> $(readlink -f "$LINK")"; else echo "absent: $LINK"; fi
  exit 0
fi

if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "refusing to overwrite non-symlink file: $LINK"
  exit 1
fi

ln -sfn "$MITTS_LINK" "$LINK"
echo "installed: $LINK -> $MITTS_LINK"

# Probe in a throwaway crate. LINK_DIR must be on PATH here, otherwise clang cannot
# resolve -fuse-ld=mitts and reports "invalid linker name", which is a PATH problem and
# not a mitts-link problem. Prepending it makes the check valid for any LINK_DIR.
export PATH="$LINK_DIR:$PATH"
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-nightly}"
# cc/ld must also be clang/wild for the same no-gcc reason the rest of the kit uses.
export CC="${CC:-clang}" CXX="${CXX:-clang++}"
PROBE="$(mktemp -d)"
mkdir -p "$PROBE/src"
printf '[package]\nname="probe"\nversion="0.1.0"\nedition="2021"\n' > "$PROBE/Cargo.toml"
printf 'fn main(){println!("mitts-link ok");}\n' > "$PROBE/src/main.rs"
export RUSTFLAGS="-C opt-level=1 -C linker=clang -C link-arg=-fuse-ld=mitts -C link-arg=-Wl,--hash-style=sysv -C link-arg=-Wl,--build-id=none"
cd "$PROBE"
if cargo build --release -q 2>"$PROBE/err.txt"; then
  out="$("$PROBE"/target/release/probe)"
  echo "clang + mitts-link probe: PASS  (program printed: $out)"
  echo "confirming gcc was not involved:"
  # Force a relink first; otherwise cargo sees everything fresh and strace records no
  # linker execve at all, which would look like a pass while proving nothing.
  touch src/main.rs
  strace -f -e trace=execve -o "$PROBE/t.txt" cargo build --release -q >/dev/null 2>&1 \
    && { n=$(grep -cE 'execve\("[^"]*/(gcc|collect2|cc1|cc1plus|ld\.bfd)"' "$PROBE/t.txt"); \
         m=$(grep -cE 'execve\("[^"]*ld\.mitts"' "$PROBE/t.txt"); \
         printf '  gcc-family execve: %s (want 0)\n  ld.mitts execve   : %s (want >=1)\n' "$n" "$m"; } \
    || echo "  (strace unavailable; skipped)"
else
  echo "clang + mitts-link probe: FAILED"; sed -n '1,8p' "$PROBE/err.txt"
fi
rm -rf "$PROBE"
