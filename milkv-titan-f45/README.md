# Milk-V Titan / Fedora 45 riscv64 build kit

Reproducible build notes and patches for this workspace on the **Milk-V Titan**
board running **Fedora Linux 45 (riscv64)**. Everything here exists because a
normal `cargo build` works but the faster toolchain stack (`mitts` + `wild`)
needed a few environment-specific adjustments to get through the same build.

Verified on:

| component | version |
|---|---|
| hardware | Milk-V Titan, riscv64 |
| OS | Fedora Linux 45 |
| rustc | 1.102.0-nightly (fb83c26bd 2026-12-12), `riscv64gc-unknown-linux-gnu` |
| cargo | 1.102.0-nightly |
| clang | 22.1.8 (Fedora 22.1.8-22.0.riscv64.fc45) |
| gcc | 16.2.1 (Red Hat 16.2.1-2) |
| wild | 0.11.0 |
| mitts | 0.5.23 (7924bb75) |
| mitts-link | 0.1.0 |
| slint | git master, 1.20.0, rev `160edfd67687a66fc17b958a488920a8e803939f` |
| euclid | 0.22.14 (crates.io) |
| yeslogic-fontconfig-sys | 6.0.2 |
| pkg-config crate | 0.3.31 |

## Contents

```
milkv-titan-f45/
  README.md                        this file
  mitts-bug-report.md              the four upstream bug reports, in full
  shim/make-pkgconfig-shim.sh      generates the PKG_CONFIG_PATH shim (Bug 3)
  patches/euclid-0.22.14-serde-feature.diff   only if Bug 1 applies to your target
  build/build-rucd-mitts.sh        one-command build of rucd-editor with mitts + wild
  repro/bug3-directive-matrix.sh   rerunnable isolated proof for Bug 3
```

## Quick start

```bash
cd rs-dma-workspace
bash milkv-titan-f45/shim/make-pkgconfig-shim.sh          # once per machine
bash milkv-titan-f45/build/build-rucd-mitts.sh            # builds rucd-editor
```

The build script is self-contained: it creates the shim if missing, exports the
environment, and builds into `target-mitts/` so it never disturbs an existing
`target/`.

## Baseline: plain cargo

Unchanged and known good. The shim is not required for cargo.

```bash
export RUSTFLAGS="-C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=wild"
cargo build --release -j 8 -p rs-dma-uml-collab-diagram
```

## Known issues on this platform

These are environment/toolchain interactions, not bugs in the UML editor code.
Each has a workaround in this kit. The full upstream-facing writeup is committed
alongside: [`mitts-bug-report.md`](mitts-bug-report.md).

### Bug 1 - `euclid` dependency feature is not propagated by mitts

`euclid` 0.22.14 gates its serde impls behind `#[cfg(feature = "serde")]`, but the
published manifest does not declare a `serde` feature, so the feature name that
consumers request resolves to nothing. cargo papers over this; mitts does not, so
`euclid::Rect<...>: serde::Serialize` is missing and compilation fails with E0277.

**Does this affect the RUCD editor? No.** Checked empirically:

| build | `i-slint-common` gets `serde`? | stock euclid | result |
|---|---|---|---|
| `slint-compiler` / `slint-lsp` (v1.19.1) | yes | no | E0277, needs `patches/` |
| `mitts build -p i-slint-common --features serde` (master 1.20.0) | yes | yes | **21 x E0277** |
| `mitts build -p i-slint-common` (master 1.20.0) | no (`default = []`) | yes | builds |
| **`rucd-editor`** (master 1.20.0) | **no** | yes | **builds, 0 errors** |

The editor's `i-slint-common` invocation has features
`color-parsing, locale-decimal-separator, markdown, shared-fontique, svg-text` and
**not** `serde`, so the bug never fires. Confirm for any future target with:

```bash
grep 'crate-name i_slint_common' build.log | grep -o 'feature="serde"'
```

`patches/euclid-0.22.14-serde-feature.diff` is kept for the `slint-compiler` /
`slint-lsp` case. Apply with:

```bash
cp -r "$(ls -d ~/.cargo/registry/src/*/euclid-0.22.14)" ~/euclid-0.22.14-patched
patch -p1 -d ~/euclid-0.22.14-patched < milkv-titan-f45/patches/euclid-0.22.14-serde-feature.diff
```

then in the workspace `Cargo.toml`:

```toml
[patch.crates-io]
euclid = { path = "/home/fedora/euclid-0.22.14-patched" }
```

and **`cargo update -p euclid`** - see Bug 4.

### Bug 2 - Qt backend makes mitts scan huge Qt WebEngine libraries

`internal/backends/qt` pulls in Qt libraries that are large enough that mitts
fingerprinting them dominates the build. Not applicable to this workspace (the
editor uses the winit/software backend), but relevant when building slint itself:

```bash
--exclude i-slint-backend-qt
```

### Bug 3 - `cargo:rerun-if-changed=/usr/lib64` makes mitts stall

**This one does affect the RUCD editor build, and the shim in `shim/` is the fix.**

`yeslogic-fontconfig-sys` 6.0.2 `build.rs` calls `pkg_config::find_library("fontconfig")`
and then emits, for each returned link path:

```text
cargo:rerun-if-changed=/usr/lib64
```

because Fedora's `fontconfig.pc` resolves `libdir` to `/usr/lib64`. cargo treats a
watched directory cheaply. mitts fingerprints it by stat-ing all ~3781 entries per
unit, which shows up as a multi-minute stall with no output.

Isolated matrix, `repro/bug3-directive-matrix.sh`, which separates the three suspects:

| case | `-L /usr/lib64` | `-l fontconfig` | `rerun-if-changed=/usr/lib64` | result |
|---|---|---|---|---|
| e0 | | | | OK (control) |
| e1 | yes | yes | yes | **STALL** |
| e2 | yes | yes | | OK |
| e3 | | | yes | **STALL** |
| e4 | small dir | yes | small dir | OK |
| e5 | via RUSTFLAGS only | yes | | OK |
| e6 | | yes | | OK |
| e7 | | | symlink dir into /usr/lib64 | OK |

The link search path is innocent; **`rerun-if-changed` on the huge directory is the
trigger.**

Fix: `shim/make-pkgconfig-shim.sh` mirrors all 304 system `.pc` files with the `-L`
flag stripped from `Libs:`. The `pkg_config` crate then returns an empty
`link_paths`, so the build script emits no `rerun-if-changed` at all. Details and the
two gotchas (rewrite the whole transitive closure; do **not** blank `libdir`, it is
also used for include paths) are in that script's header.

`/usr/lib64` is in the linker driver's default search path, so the dropped `-L` is
redundant. Verified on the built binary: `libfontconfig.so.1` is still in
`DT_NEEDED` and resolves, and the editor runs.

Alternative that also works but changes runtime behaviour - fontconfig gets loaded
with `dlopen` instead of dynamic linkage. Use for diagnosis, not for normal builds:

```bash
RUST_FONTCONFIG_DLOPEN=1 mitts build --release
```

### Bug 4 - `[patch.crates-io]` + stale `Cargo.lock` gives a false ambiguity error

With an euclid path patch present but `Cargo.lock` still pointing at the registry
entry, mitts reports:

```text
Ambiguous dependency specification 'euclid' in Cargo.lock
```

even though the lock has exactly one `name = "euclid"` entry. cargo accepts the same
state. Fix by refreshing the lock:

```bash
cargo update -p euclid
```

### `--linker=mitts` conflicts with the clang + wild recipe

`mitts --linker=mitts` and `-C linker=clang` cannot be combined:

```text
x --linker=mitts conflicts with the rustc linker option `linker=clang`
```

Dropping the clang/wild flags lets the build succeed, but the report line shows it
then silently uses the system gcc driver and **bfd**, not wild and not mitts' own
linker:

```text
linker: /usr/lib64/ccache/gcc (gcc (GCC) 16.2.1 ...) with bfd (mitts-link 0.1.0)
```

`mitts build --help` describes `--linker` as targeting "native Linux x86-64 or Apple
Silicon executables", which matches: on riscv64 there is no benefit here.

**Recommendation on this board: do not use `--linker=mitts`.** Use mitts as the build
scheduler and keep `-C linker=clang -C link-arg=-fuse-ld=wild`, which is what
`build/build-rucd-mitts.sh` does and what produces a confirmed
`clang ... with wild (Wild 0.11.0)` link step.

## Measured results

All builds below are `--release`, `-j 8`, on this board.

| recipe | outcome |
|---|---|
| cargo + clang + wild, rucd-editor | works (pre-existing baseline) |
| mitts + clang + wild, slint 1.19.1 `slint-compiler`/`slint-lsp`, Bugs 1-3 worked around | 898.93 s, 479 compiled, 107 cached, 0 errors |
| mitts `--linker=mitts`, slint 1.19.1, Bugs 1-3 worked around | 814.72 s, 435 compiled, 151 cached, but links with gcc + bfd |
| mitts + clang + wild, rucd-editor, euclid patched | 691.92 s, 413 compiled, 103 cached, 0 errors |
| **mitts + clang + wild, rucd-editor, zero patches, shim only** | **178.12 s, 24 compiled, 492 cached, 0 errors** |

Output equality was checked, not assumed:

- `slint-compiler` built by mitts produced byte-identical C++ codegen for
  `src/mainwindow.slint` versus the cargo build (732253 bytes).
- `slint-lsp` reported the same 14 LSP capabilities as the cargo build.
- `rucd-editor` built by mitts prints the same banner and renders identically.
- Binary size differences were confined to debug sections.

## Cache and scratch layout

- mitts shared cache stays on NVMe: `~/.cache/mitts` (about 29 GB). Do not move it to
  the ramdisk.
- `/mnt/rust-ramdisk` is `tmpfs`: fast, **wiped on reboot**. Nothing needed
  permanently may live there, which is why the shim moved to
  `~/.local/share/milkv-titan-f45/shim`.
- Builds write into `target-mitts/` so the established `target/` stays intact.
- Do not run two mitts builds against the same cache concurrently; interleaved output
  and lock contention produced misleading timings earlier in this investigation.
- `mitts-bug-report.md` is the copy of the report kept in-repo so the patches and the
  diagnosis travel together. The working copy outside the repo
  (`../mitts-feature-bug-report.md`) may be slightly ahead; sync it back on edit.

## Follow-ups

- Upstream: euclid feature declaration gap (Bug 1), and the two mitts behaviours
  (Bugs 3 and 4).
- Slint version decision is still open: the workspace uses git master 1.20.0 while the
  installed `slint-compiler` / `slint-lsp` binaries are tagged v1.19.1. Both build and
  both produce identical codegen for this project's `.slint` files.
- This workspace's `rs-dma-lib` and `rs-dma-uml-collab-diagram` are git submodules, so
  a from-scratch clone needs `git submodule update --init --recursive` before the build
  script can work.
