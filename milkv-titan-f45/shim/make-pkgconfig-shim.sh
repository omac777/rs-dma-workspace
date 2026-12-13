#!/bin/bash
# Pkg-config shim: stops yeslogic-fontconfig-sys from making mitts fingerprint
# /usr/lib64. Milk-V Titan / Fedora 45 riscv64 specific. See ../README.md Bug 3.
#
# Root cause
#   yeslogic-fontconfig-sys-6.0.2/build.rs does:
#       let library = pkg_config::find_library("fontconfig").unwrap();
#       for dir in library.link_paths.iter().filter(|d| d.exists()) {
#           println!("cargo:rerun-if-changed={}", dir.display());
#       }
#   The pkg-config crate runs, with PKG_CONFIG_ALLOW_SYSTEM_LIBS=1:
#       pkg-config --libs --cflags fontconfig
#   On Fedora riscv64 that prints "-L/usr/lib64 -lfontconfig", so link_paths =
#   ["/usr/lib64"] and the build script emits cargo:rerun-if-changed=/usr/lib64.
#   cargo tolerates a huge watched directory; mitts fingerprints it by stat-ing all
#   ~3781 entries on every unit, which looks like a stall.
#
#   Proof by isolation (see ../repro/): the trigger is the rerun-if-changed directive
#   alone. -L /usr/lib64 without it is fine, and rerun-if-changed on a small directory
#   is fine.
#
# Fix
#   Remove the -L flag from the Libs line of every mirrored .pc file. Then link_paths
#   is empty and no rerun-if-changed is emitted at all.
#   Two subtleties:
#     * Rewrite ALL .pc files. fontconfig.pc pulls in freetype2 and libxml-2.0 through
#       Requires.private and the closure is traversed; one un-rewritten file puts
#       /usr/lib64 back in.
#     * Do NOT change libdir itself. It is also used for include paths, e.g.
#       glib-2.0.pc has -I${libdir}/glib-2.0/include, and blanking libdir silently
#       breaks C header resolution (glibconfig.h disappears).
#
#   Linking still works: /usr/lib64 is already in the default search path of the
#   gcc/clang driver that rustc invokes, so the explicit -L is redundant. Checked on
#   the produced binary: libfontconfig.so.1 is still in DT_NEEDED and resolves.
#
# Usage
#   eval "$(bash make-pkgconfig-shim.sh --print-env)"
#   or: bash make-pkgconfig-shim.sh   then export the PKG_CONFIG_PATH it prints.
#
# Idempotent. Writes outside the repo, default $HOME/.local/share/milkv-titan-f45.
set -euo pipefail

SHIM_ROOT="${SHIM_ROOT:-$HOME/.local/share/milkv-titan-f45/shim}"
SRC_DIRS="${SRC_DIRS:-/usr/lib64/pkgconfig /usr/share/pkgconfig}"

if [ "${1:-}" = "--print-env" ]; then
  echo "export PKG_CONFIG_PATH=$SHIM_ROOT/pc"
  exit 0
fi

mkdir -p "$SHIM_ROOT/pc" "$SHIM_ROOT/lib"
rm -f "$SHIM_ROOT"/pc/*.pc

count=0
for dir in $SRC_DIRS; do
  [ -d "$dir" ] || continue
  for src in "$dir"/*.pc; do
    [ -e "$src" ] || continue
    # Drop -L for the system lib dir, in both the literal and ${libdir} forms.
    # -l names, Cflags and the libdir definition are left alone.
    sed -E \
      -e '/^(Libs|Libs\.private):/ {
            s/-L\$\{libdir\}[[:space:]]*//g
            s/-L\/usr\/lib64[[:space:]]*//g
            s/-L\/usr\/lib[[:space:]]*//g
            s/^-L\$\{libdir\}$//
            s/^-L\/usr\/lib64$//
            s/^-L\/usr\/lib$//
          }' \
      "$src" > "$SHIM_ROOT/pc/$(basename "$src")"
    count=$((count+1))
  done
done
echo "rewrote $count .pc files into $SHIM_ROOT/pc"
echo
echo "export PKG_CONFIG_PATH=$SHIM_ROOT/pc"
echo

# ---- verification -------------------------------------------------------------
# Use exactly the env the pkg_config crate sets, otherwise pkg-config hides -L and
# the check proves nothing.
xsys() { PKG_CONFIG_ALLOW_SYSTEM_LIBS=1 PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1 \
         PKG_CONFIG_PATH="$SHIM_ROOT/pc" pkg-config "$@"; }

fail=0
echo "--- must show NO -L (that is what stops the fingerprint) ---"
for p in fontconfig freetype2 libxml-2.0 glib-2.0; do
  out="$(xsys --libs "$p" 2>/dev/null || true)"
  case "$out" in *-L*) echo "FAIL $p still has -L: $out"; fail=1;; *) echo "ok   $p: $out";; esac
done
echo "--- system -L must still be gone with the real PKG_CONFIG_PATH order ---"
out="$(PKG_CONFIG_ALLOW_SYSTEM_LIBS=1 PKG_CONFIG_PATH="$SHIM_ROOT/pc:$SRC_DIRS" pkg-config --libs fontconfig freetype2)"
case "$out" in */usr/lib64*) echo "FAIL leaks /usr/lib64: $out"; fail=1;; *) echo "ok   $out";; esac
echo "--- include paths must still be real ---"
inc="$(xsys --cflags glib-2.0)"
echo "$inc" | grep -q -- '-I/usr/lib64/glib-2.0/include' && echo "ok   glib include preserved" \
  || { echo "FAIL glib include lost: $inc"; fail=1; }
for d in $(echo "$inc" | tr ' ' '\n' | sed -n 's/^-I//p'); do
  [ -f "$d/glibconfig.h" ] && { echo "ok   found glibconfig.h in $d"; break; }
done
echo "--- -l names preserved ---"
xsys --libs fontconfig | grep -q -- '-lfontconfig' && echo "ok   -lfontconfig kept" || { echo "FAIL -lfontconfig lost"; fail=1; }
echo "--- shim lib dir stays empty (cheap if anything does fingerprint it) ---"
echo "entries: $(ls -A "$SHIM_ROOT/lib" | wc -l)"

[ $fail -eq 0 ] && echo "SHIM OK" || { echo "SHIM CHECKS FAILED"; exit 1; }
