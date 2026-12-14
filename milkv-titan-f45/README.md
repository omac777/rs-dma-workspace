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
  shim/install-ld-mitts.sh         ld.mitts symlink so clang can use mitts-link
  patches/euclid-0.22.14-serde-feature.diff   only if Bug 1 applies to your target
  build/_rucd-env.sh               shared env sourced by every build-verbose-rucd-* script
  build/build-verbose-rucd-mitts-clang-wild-debug.sh
  build/build-verbose-rucd-mitts-clang-wild-debug-mcp.sh
  build/build-verbose-rucd-mitts-clang-wild-release.sh
  build/build-verbose-rucd-mitts-clang-mitts-link-debug.sh
  build/build-verbose-rucd-mitts-clang-mitts-link-debug-mcp.sh
  build/build-verbose-rucd-mitts-clang-mitts-link-release.sh
  build/build-verbose-rucd-mitts-gcc-bfd-evidence.sh   ARCHIVED, refuses to run
  build/build-verbose-slint-mitts-clang-wild-debug.sh   slint-compiler / slint-lsp, all workarounds
  repro/bug3-directive-matrix.sh   rerunnable isolated proof for Bug 3
```

## Script naming convention

```
build-verbose-rucd-<scheduler>-<compiler>-<linker>-<mode>.sh
```

Every element is in the name, so `ls` alone answers *which script uses what* without opening
a file or trusting an environment default:

| field | values | meaning |
|---|---|---|
| `verbose` | always present | runs `mitts ... build -v`. In the name on purpose: the verbose log is the only evidence of which linker really ran |
| `mitts` | always present | scheduler; no cargo variant is shipped |
| `clang` | only value | C/C++ compiler **and** link driver rustc invokes. No gcc-named recipe exists, by policy |
| linker | `wild` / `mitts-link` | `wild` = `clang -fuse-ld=wild`, validated default, keeps symbols. `mitts-link` = `clang -fuse-ld=mitts`, also gcc-free but loses `.symtab`/`.debug_*`/build-id |
| `mode` | `debug` / `debug-mcp` / `release` | `debug` = opt-level 1, codegen-units 32, lto off. `debug-mcp` = same plus `--features slint/mcp` and `SLINT_BACKEND=headless-skia`. `release` = stock profile, no overrides |

`debug` means *fast to iterate*, not *gdb-steppable*. Every script builds through the
cargo `release` profile (`--release`), which defaults to `debug = 0`, so a plain `debug`
run links a binary with symbol names but no Rust line tables. The `.debug_*` sections wild
adds come from the skia/slint C++ objects, not from Rust. For source-level debugging pass
the level explicitly, which is recorded in the provenance sidecar as part of `RUSTFLAGS`:

```sh
DEBUGINFO=2 bash build/build-verbose-rucd-mitts-clang-wild-debug-mcp.sh
```

`report_artifact` then prints the measured truth for every build (`nm symbols`,
`rust .rs DIEs`, `DWARF line`) and says so when line info is absent, rather than letting
the script name imply a capability the flags never requested.

Three guardrails keep the name honest:

1. `_rucd-env.sh` requires `LINKER`, `CC`, `CXX` and `RUSTFLAGS_BASE` from the caller and has
   no fallback defaults, and each script assigns them *after* reading the environment, so an
   inherited `LINKER=bfd CC=gcc` cannot hijack a clang-wild script. Verified by test.
2. After the build the script greps the verbose log for the linker line and counts
   `gcc`/`cc1plus`/`collect2`/`ld.bfd` occurrences, reporting `gcc leakage` and flagging a
   policy violation on any non-zero count.
3. It prints the `opt-level` values actually passed to rustc, so a `release` label cannot
   quietly hide an `opt-level=1` build.

Target directories carry the same triple (`target-mitts-clang-wild-debug/`, …) so two
linkers can never overwrite each other's artifact silently.

## Binary naming and provenance

After a successful build each script hardlinks the result to a name carrying the recipe:

```text
target-mitts-clang-mitts-link-debug-mcp/release/
  rucd-editor                                                        canonical, what mitts expects
  rucd-editor.build-verbose-rucd-mitts-clang-mitts-link-debug-mcp     same inode, long name
  rucd-editor.build-verbose-rucd-mitts-clang-mitts-link-debug-mcp.provenance.txt
```

`rucd-editor.<script-name-without-.sh>`. A hardlink, not a copy, so a long name costs no
disk; `ln -f` refreshes it on re-runs. If you collect artifacts into one directory the name
says which recipe made each one, which the bare `rucd-editor` cannot.

The sidecar records what was actually used rather than what was intended: scheduler,
compiler, linker, mode, features, resolved `RUSTFLAGS`, `--config` overrides, target dir,
size, wall and mitts-internal time, unit counts, gcc-leakage count, error count, cache dir,
the log path, `uname -a` and an ISO timestamp. That is enough to reproduce a binary months
later from the artifact alone.

No recipe in this kit uses gcc or the GNU linker. See *Toolchain policy* below.

## Quick start

```bash
cd rs-dma-workspace
git submodule update --init --recursive               # first time only
bash milkv-titan-f45/shim/make-pkgconfig-shim.sh     # once per machine
bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
```

Each script is self-contained: it generates the shim if missing, exports the environment,
builds into its own triple-named `target-mitts-<compiler>-<linker>-<mode>/` so an existing
`target/` is never disturbed, prints the resolved command before running it, wraps the build
in `time`, and appends a `TIMING` line to a durable log under
`~/.local/share/milkv-titan-f45/logs/`.

Select the toolchain by choosing the **file**, not by setting `LINKER`: each script assigns
`LINKER`, `CC` and `RUSTFLAGS_BASE` after the environment is read, so an outside `LINKER=`
cannot make a clang-wild script run something else. Remaining tunables are env vars, so a
run is still reproducible from a clone:

```bash
DRY_RUN=1 bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
CACHE=off bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
JOBS=4    bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
SLINT_BACKEND= bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug-mcp.sh
```

The mitts-link scripts need the linker name discoverable first:

```bash
bash milkv-titan-f45/shim/install-ld-mitts.sh   # ld.mitts -> mitts-link, self-probed
bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-mitts-link-debug-mcp.sh
```

`build-verbose-rucd-mitts-gcc-bfd-evidence.sh` is an archived record of the off-policy
experiment and **refuses to run** (exit 64). Its header carries the evidence and the exact
command that produced it; see *Toolchain policy*.

The field after `build-verbose-` is the *subject* of the build, not always rucd. The one
`slint` script is separate because building slint itself is a different tree with a
different dependency problem, and its name says so: `mitts` + `clang` + `wild` + `debug`.

`PACKAGE` only selects packages that exist in this workspace. Building slint itself is a
different tree and needs the extra flags from Bug 1 and Bug 2, so use
`build/build-verbose-slint-mitts-clang-wild-debug.sh` for that; it applies all four
workarounds against a git worktree of `~/slint` and leaves the pristine checkout alone.

## Toolchain policy: no gcc, no GNU ld

Standing rule for this board. Every recipe here is rustc + clang, with either wild or
mitts-link as the link backend. Nothing here invokes gcc, `cc1plus`, `collect2` or
`ld.bfd`.

Verified with `strace -f -e trace=execve` on a mitts build of the default recipe:

```text
execve targets: rustc, clang, /home/fedora/.cargo/bin/ld.wild, mitts
gcc-family execve: 0        ld.wild execve: 26
```

and on the full rucd-editor build log: `/usr/bin/gcc` 0 hits, `collect2` 0, `ld.bfd` 0,
with 26 `ld.wild` invocations. C and C++ dependencies are compiled by clang too (25 clang
invocations from build scripts), because the `cc` crate otherwise auto-detects and picks
gcc. The scripts therefore set `CC=clang` and `CXX=clang++` (required by `_rucd-env.sh`, no
silent default) and report a `gcc leakage` count after every run, failing the run if the
number is not zero. Note there is no `LD=wild` export: the `cc` crate honours `CC`, `CXX`,
`AR`, `RANLIB` and `CROSS_COMPILE` but not `LD`, so the link backend is selected only
through `RUSTFLAGS`.

One clarification, because the names are easy to conflate:

| phrase | what it means | gcc? |
|---|---|---|
| **mitts** as build scheduler | `mitts build`, replaces cargo | no |
| **wild** as linker | `-C linker=clang -C link-arg=-fuse-ld=wild` | no |
| **mitts-link** as linker | `-C linker=clang -C link-arg=-fuse-ld=mitts` | no |
| **`mitts build --linker=mitts`** | hands link selection to mitts | **yes** |

The last row is the trap. It does not mean "use mitts-link", it means "let mitts choose
the linker", and on riscv64 that choice is gcc + `ld.bfd`. That is why the scripts refuse
it without `ALLOW_GCC=1`, and why the gcc-free route to the mitts linker is
`-fuse-ld=mitts` through clang.

### clang + wild (validated end to end)

This is what produced the working `rucd-editor` throughout this kit, and what was
compared byte-for-byte against the cargo build:

```bash
export RUSTUP_TOOLCHAIN=nightly
export CC=clang CXX=clang++
export PKG_CONFIG_PATH=$HOME/.local/share/milkv-titan-f45/shim/pc
export RUSTFLAGS="-C opt-level=1 -Z threads=1 -C linker=clang -C link-arg=-fuse-ld=wild"
mitts build -v --release -j 8 -p rs-dma-uml-collab-diagram
```

### clang + mitts-link (also gcc-free)

```bash
bash milkv-titan-f45/shim/install-ld-mitts.sh             # makes ld.mitts -> mitts-link
bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-mitts-link-debug.sh
```

One script per linker per mode: `debug`, `debug-mcp` and `release` for wild, and the same
three for mitts-link. The linker is in the file name, and an inherited `LINKER=` cannot
override it.

`shim/install-ld-mitts.sh` self-verifies with `strace` and reports
`gcc-family execve: 0` plus `ld.mitts execve: 1`. Requirements learned from hard errors
rather than warnings, all three mandatory:

```text
mitts-link: only --hash-style=sysv is supported    -> -C link-arg=-Wl,--hash-style=sysv
mitts-link: only --build-id=none is supported      -> -C link-arg=-Wl,--build-id=none
invalid linker name in argument '-fuse-ld=mitts'   -> ld.mitts's directory must be on PATH
```

Accept before choosing it over wild: `--build-id=none` is a mitts-link restriction, not a
preference, so those binaries have no `.note.gnu.build-id` and `debuginfod`, symbol
servers, and build-id keyed `perf` resolution stop working on them. The same linker also
emits no `.symtab` and no `.debug_*` sections. See
`build-verbose-rucd-mitts-gcc-bfd-evidence.sh` and *Linker comparison* below for the
measured ELF differences.

### Baseline: plain cargo

Unchanged and known good; the shim is not required for cargo. Same gcc-free flags.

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
PATCHED=/home/fedora/milkv-titan-f45-vibe-jcode/euclid-0.22.14-patched-sam
cp -r "$(ls -d ~/.cargo/registry/src/*/euclid-0.22.14)" "$PATCHED"
patch -p1 -d "$PATCHED" < milkv-titan-f45/patches/euclid-0.22.14-serde-feature.diff
```

then in the workspace `Cargo.toml`:

```toml
[patch.crates-io]
euclid = { path = "/home/fedora/milkv-titan-f45-vibe-jcode/euclid-0.22.14-patched-sam" }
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

### Off-policy experiment record: `mitts build --linker=mitts`

Kept so the gcc route is not rediscovered later. Refused by the scripts unless
`ALLOW_GCC=1`; see *Toolchain policy*. It cannot be combined with clang, and when it runs
the link goes through the C compiler driver:

```text
x --linker=mitts conflicts with the rustc linker option `linker=clang`

rustc -> /home/fedora/.cargo/bin/mitts   (rustc is given -C linker=.../bin/mitts)
       -> /usr/bin/gcc -> collect2 -> <staged-dir>/ld.bfd

linker: /usr/lib64/ccache/gcc (gcc (GCC) 16.2.1 ...) with bfd (mitts-link 0.1.0)
```

The build did complete on rucd-editor: 731 s wall / 739.40 s internal, 415 compiled, 101
cached, 0 errors, same v0.2 banner and identical render output, `libfontconfig.so.1` still
in `DT_NEEDED`, all `ldd` deps resolve. So Bug 3's shim does not break linkage in that
mode either, which was worth confirming separately.

It emits a structurally different ELF from the same source and profile:

| | clang + wild | gcc + `--linker=mitts` |
|---|---|---|
| size | 37,463,664 | 25,740,272 |
| section headers | 41 | 21 |
| named `.text` / `.rodata` / `.data` | present | absent |
| `.symtab` | present | absent |
| `.note.gnu.build-id` | present | absent |
| `.comment` (GCC tag) | present | absent |

Code is still present - the first `LOAD` segment carries `R E`, the entry point is set,
and the program runs - the named section headers are simply not emitted. So the 11.7 MB
gap is not only debug info: after `strip --strip-debug` on the wild build (30,988,648) the
other binary is still about 5.2 MB smaller. Practical cost is tooling: without `.symtab`
and section headers, `objdump -d`, `nm`, backtraces, `perf`, and build-id based symbol
lookup all lose information.

Unconfirmed detail, recorded so it is not mistaken for fact: the staged binary was named
`ld.bfd` while mitts labels the backend `mitts-link 0.1.0`, so the likely mechanism is
mitts staging its own linker under the name the gcc driver looks up. The staging directory
lives under `~/.jcode/scratch/mitts-linker-<pid>-<n>/` and is deleted as soon as the link
finishes, which takes under a second on a small crate, so repeated attempts to hash that
file and compare it against `~/.cargo/bin/mitts-link` never caught it in time. Whether the
implementation is genuinely mitts-link or the system bfd is therefore taken from mitts' own
report line, not independently verified. This does not affect the conclusion, since both
possibilities involve gcc.

## Measured results

All builds below are `--release`, `-j 8`, on this board.

Read these numbers with care. Two different clocks appear: **wall** (outer `time`, the
whole command including startup and resolution) and **mitts internal** (the
`completed in` line mitts prints for its own profile). They are not interchangeable, and
the gap between them is not fixed cost - it scales with how much work the run skipped.

The column that decides comparability is **units compiled vs from the cache**. A warm run
that compiles 24 units and a cold run that compiles 413 are different experiments, and
comparing their totals directly is meaningless. Earlier revisions of this file listed
cold and warm figures side by side without saying so.

For trustworthy timings use any `build-verbose-rucd-*` script: it wraps the build in `time`,
records wall, internal, unit counts, features and linker on one `TIMING` line in a persistent
log, and for cold runs passes `--no-cache` into its own target dir.

```bash
bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
CACHE=off bash milkv-titan-f45/build/build-verbose-rucd-mitts-clang-wild-debug.sh
```

| recipe | wall | mitts internal | units | errors |
|---|---|---|---|---|
| cargo + clang + wild, rucd-editor | works, pre-existing baseline | - | - | 0 |
| mitts + clang + wild, rucd-editor, zero patches, shim only | 178.12 s | 178.12 s | 24 compiled, 492 cached | 0 |
| mitts + clang + wild, rucd-editor, euclid patched | 691.92 s | 691.92 s | 413 compiled, 103 cached | 0 |
| mitts + clang + wild, slint 1.19.1 compiler+lsp, Bugs 1-3 worked around | 898.93 s | 898.93 s | 479 compiled, 107 cached | 0 |
| mitts `--linker=mitts`, slint 1.19.1, Bugs 1-3 worked around | 814.72 s | 814.72 s | 435 compiled, 151 cached | 0, but gcc driver |
| mitts `--linker=mitts`, rucd-editor, zero patches | 731 s | 739.40 s | 415 compiled, 101 cached | 0, but gcc driver |

The two `--linker=mitts` rows are kept only as evidence of what that flag does; they are
not recommended recipes. See the linker section above.

Only the two clang + wild rucd rows and the `--linker=mitts` rucd row were run in this
kit's scripts. The wall figure for the last one is reconstructed from process start and
binary mtime, since that run predates the `time` wrapper being added to the script; every
future run logs wall and internal together. The three slint rows came from the earlier
standalone recipes.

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
