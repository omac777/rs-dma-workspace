#!/bin/bash
# Isolated reproduction of Bug 3: mitts stalls on cargo:rerun-if-changed=<huge dir>.
# Builds eight ~20-line crates that differ only in which build-script directives they
# emit, so the three suspects (link search path, link name, watched directory) are
# separated instead of guessed at. See ../README.md.
#
# This is the matrix that corrected an earlier wrong conclusion in this investigation.
# The first hypothesis was that -L /usr/lib64 during linking caused the stall. It does
# not: e2 has -L plus -l and finishes. e3 has neither and still stalls. The trigger is
# the rerun-if-changed directive on a large directory.
#
# Usage:  bash run-matrix.sh [case]        case in e0..e7, default all
# Requires: mitts, and a large directory to watch (override with BIGDIR=/path).
set -uo pipefail

BIGDIR="${BIGDIR:-/usr/lib64}"
JOBS="${JOBS:-4}"
ROOT="${ROOT:-/tmp/mitts-bug3-matrix.$$}"
mkdir -p "$ROOT"
echo "scratch: $ROOT   watched dir: $BIGDIR ($(ls -A "$BIGDIR" | wc -l) entries)"

mkcase() {
  local name="$1" buildrs="$2"
  mkdir -p "$ROOT/$name/src"
  cat > "$ROOT/$name/Cargo.toml" <<EOF
[package]
name = "$name"
version = "0.1.0"
edition = "2021"
EOF
  [ -n "$buildrs" ] && printf '%s\n' "$buildrs" > "$ROOT/$name/build.rs"
  echo 'pub fn main() { println!("{name} built"); }' | sed "s/{name}/$name/" > "$ROOT/$name/src/main.rs"
}

# e0 control: plain rerun-if-changed on build.rs
mkcase e0 'fn main() { println!("cargo:rerun-if-changed=build.rs"); }'
# e1 all three: -L /usr/lib64 + -l fontconfig + watch /usr/lib64
mkcase e1 'fn main() {
    println!("cargo:rustc-link-search=native=/usr/lib64");
    println!("cargo:rustc-link-lib=fontconfig");
    println!("cargo:rerun-if-changed=/usr/lib64");
}'
# e2 link flags only, no watch
mkcase e2 'fn main() {
    println!("cargo:rustc-link-search=native=/usr/lib64");
    println!("cargo:rustc-link-lib=fontconfig");
}'
# e3 watch only, no link flags
mkcase e3 'fn main() { println!("cargo:rerun-if-changed=/usr/lib64"); }'
# e4 all three but on a small directory
mkcase e4 'fn main() {
    println!("cargo:rustc-link-search=native=/tmp");
    println!("cargo:rustc-link-lib=fontconfig");
    println!("cargo:rerun-if-changed=/tmp/mitts-bug3-small");
}'
mkdir -p /tmp/mitts-bug3-small; touch /tmp/mitts-bug3-small/a /tmp/mitts-bug3-small/b
# e5 no build script; link flags via RUSTFLAGS only
mkcase e5 ''
# e6 link name only
mkcase e6 'fn main() { println!("cargo:rustc-link-lib=fontconfig"); }'
# e7 watch a directory that only contains a symlink into /usr/lib64
mkdir -p /tmp/mitts-bug3-indirect && ln -sf "$BIGDIR" /tmp/mitts-bug3-indirect/link
mkcase e7 'fn main() { println!("cargo:rerun-if-changed=/tmp/mitts-bug3-indirect"); }'

CASES="${*:-e0 e1 e2 e3 e4 e5 e6 e7}"
printf '%-4s %-10s %s\n' case seconds outcome
for c in $CASES; do
  cd "$ROOT/$c" || continue
  start=$(date +%s)
  if [ "$c" = e5 ]; then
    RUSTFLAGS="-L /usr/lib64 -l fontconfig" timeout 420 mitts build --release -j "$JOBS" > "$ROOT/$c.log" 2>&1
  else
    timeout 420 mitts build --release -j "$JOBS" > "$ROOT/$c.log" 2>&1
  fi
  rc=$?; dur=$(( $(date +%s) - start ))
  [ $rc -eq 124 ] && verdict="STALL (timeout 420s)" || verdict="ok ${dur}s (rc=$rc)"
  printf '%-4s %-10s %s\n' "$c" "${dur}s" "$verdict"
done
echo
echo "Expected (measured on this board): e1 and e3 stall, everything else finishes."
echo "Logs: $ROOT/*.log"
