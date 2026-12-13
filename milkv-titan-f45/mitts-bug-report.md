# mitts 0.5.23: dependency feature not propagated (euclid/serde dropped)

Reported by David Marceau + Jcode on Milk-V Titan (riscv64, Fedora 45).
 mitts 0.5.23 (7924bb7599f7d21ebe9ae4707b6e9b6a158c02c9), nightly 1.102.0.

## Summary
When a dependency requests a feature on another crate via the
`dep/feature` syntax, mitts does not always activate that feature on the
target crate, while cargo does. The result is a compile failure that only
appears under mitts.

Real-world impact: slint 1.19.1 cannot build its `slint-compiler` /
`slint-lsp` packages under mitts. `i-slint-common` declares:

    serde = ["dep:serde", "euclid/serde"]

`euclid` 0.22.14 gates its serde impls behind `#[cfg(feature = "serde")]`.
Under cargo the `euclid/serde` request is honored and everything compiles.
Under mitts the feature is dropped, so `euclid::Rect` has no
`Serialize`/`Deserialize` and the build fails with 10 errors:

    error[E0277]: the trait bound `euclid::Rect<i32, UnknownUnit>:
    serde::Serialize` is not satisfied
       --> internal/common/pre_rendered.rs:65:38

## Minimal reproduction
A standalone crate, no slint involved:

Cargo.toml:
    [package]
    name = "euclidtest"
    version = "0.1.0"
    edition = "2021"

    [dependencies]
    euclid = { version = "0.22.1", default-features = false, features = ["serde"] }
    serde = { version = "1", features = ["derive"] }
    serde_json = "1"

src/main.rs:
    use euclid::{Rect, UnknownUnit};
    #[derive(serde::Serialize, serde::Deserialize)]
    struct W { r: Rect<i32, UnknownUnit> }
    fn main() {
        let w = W { r: Rect::new((1, 2).into(), (3, 4).into()) };
        println!("{}", serde_json::to_string(&w).unwrap());
    }

### cargo (correct)
    $ cargo +nightly build --release
    Finished release profile
    $ ./euclidtest
    {"r":{"origin":[1,2],"size":[3,4]}}

### mitts (broken)
    $ mitts build --release
    error[E0277]: the trait bound `Rect<i32, UnknownUnit>: serde::Serialize`
    is not satisfied
    ... (4+ errors, build fails)

## Observed difference
- cargo: activates `euclid`'s `serde` feature from the requesting crate's
  `features = ["serde"]`, serde impls present, compiles and runs.
- mitts 0.5.23: the same request does not activate the feature; the serde
  impls are absent; compile fails.

## Scope of the trigger (refined, 2026-12-13)

The bug needs `i-slint-common`'s own `serde` feature to be **on**, since that is what carries
`euclid/serde`. `i-slint-common` has `default = []`, so a build that pulls it in without `serde`
never hits this. Measured cases:

| target | `i-slint-common` features | result |
|---|---|---|
| `slint-compiler` / `slint-lsp` (v1.19.1) | includes `serde` | E0277, needs the euclid patch |
| `mitts build -p i-slint-common --features serde` (master 1.20.0, stock euclid) | `serde` | **21 x E0277** |
| `mitts build -p i-slint-common` (master 1.20.0, stock euclid) | none (default = []) | builds fine |
| the RUCD editor app (master 1.20.0, stock euclid, no `[patch]`) | `color-parsing, locale-decimal-separator, markdown, shared-fontique, svg-text` - no `serde` | **builds clean, 0 errors, wild linker** |

So the reproduction is precise and feature-gated, and a consumer only inherits it if it enables
`serde` (directly or via a feature that implies it). Verified the same way on v1.19.1 and on git
master 1.20.0 at rev 160edfd6, so it is not a tag-specific fluke.

## Workaround 2 - often not needed at all

Check whether `i-slint-common` really gets `serde` in *your* build before adding a patched euclid.
`grep 'crate-name i_slint_common' <build log> | grep -o 'feature="serde"'` is the direct test.

The RUCD editor (the real project that started this investigation) was rebuilt with its workspace
fully reverted - no `[patch.crates-io]`, stock registry euclid 0.22.14, master 1.20.0 slint - and
mitts succeeded: 516 units, 0 errors, `release profile completed in 178.12s`, linker
`clang ... with wild (Wild 0.11.0)`, and the binary runs with the same output as the cargo-built
one. Only the Bug 3 pkg-config shim was actually required for that project.

The earlier v1.19.1 slint build of `slint-compiler` / `slint-lsp` genuinely needs Bug 1's
workaround because those crates enable `i-slint-common/serde` transitively; the patched euclid at
`~/euclid-0.22.14-patched` stays necessary for that case.

## Environment
- mitts 0.5.23 (7924bb75)
- rustc 1.102.0-nightly (fb83c26bd 2026-12-12), riscv64gc-unknown-linux-gnu
- Fedora Linux 45, Milk-V Titan (riscv64)
- euclid 0.22.14 from crates.io

## Notes
The published euclid 0.22.14 manifest does not list `serde` in its
`[features]` table (only default/libm/std/unstable), yet its source gates
impls behind `#[cfg(feature = "serde")]` and declares serde as an optional
dependency in Cargo.toml.orig. cargo resolves this (implicit feature from
the optional dep); mitts appears not to. Either way, cargo is the reference
behavior and mitts diverges from it.

Workaround used: a `[patch.crates-io]` copy of euclid 0.22.14 with
`serde = ["dep:serde"]` added to `[features]` and serde marked
`optional = true`. That makes the slint build succeed under mitts.

---

# Bug 2: workspace member with huge system-lib deps stalls the scan

Even with `-p slint-compiler -p slint-lsp` (which do not depend on the Qt
backend), mitts scans the whole workspace, including `internal/backends/qt`.
That backend's dependency chain touches the system Qt WebEngine library
(`/usr/lib64/libQt6WebEngineCore.so.6.11.2`, 267 MB). mitts re-reads it in
a tight loop: one thread pinned at ~95% CPU, ~1400 `read` syscalls/sec, zero
worker processes, no cache writes, no compilation. After 20+ minutes the
build had produced nothing.

Observed via `strace -p <thread> -c`: 96% of time in `read`, all on the
Qt WebEngine `.so`. The jobserver `pool.fifo` was held but never granted
slots (no children spawned).

Workaround used: `--exclude i-slint-backend-qt`. Since the Qt backend is
not a real dependency of slint-compiler/slint-lsp (only an optional
`backend-qt` feature, off by default), excluding it changes no output; it
just keeps mitts from scanning the WebEngine library.

---

# Bug 4 (found while applying the Bug 1 workaround): `[patch.crates-io]` with a stale lockfile

Adding the Bug 1 euclid patch to `slint/Cargo.toml` and then running mitts fails immediately
with a message that cargo never produces:

```
  x Ambiguous dependency specification 'euclid' in Cargo.lock (2 matching
  | packages found; specify version and source)
```

The lockfile at that point still had exactly one `[[package]] name = "euclid"` entry (verified
with `grep -c`), the registry one. So the two "matching packages" mitts counts must be the
registry entry plus the patched path source implied by `[patch.crates-io]`, which cargo resolves
without complaint. After a plain:

```sh
cargo update -p euclid   # Adding euclid v0.22.14 (/home/fedora/euclid-0.22.14-patched)
                         # Removing euclid v0.22.14
```

the lock has one entry pointing at the path source and mitts starts fine. Worth noting because
mitts aborts on a state that cargo treats as normal, and the error text ("specify version and
source") points the user at a fix that is not actually available to them - the duplicate is
created by the patch mechanism, not by anything they wrote.

---

# Bug 3 (root-caused + 8-case directive matrix + 2 verified workarounds): `cargo:rerun-if-changed` on a huge directory makes mitts stall

## The symptom

Once the DAG reaches the fontconfig sys crate, a single mitts thread pins at ~70-95% CPU and
repeatedly reads the *entire* system library directory:

  - `/usr/lib64` on this host is 4.2 GB: 4933 `.so` plus 239 `.a` files, including 856 MB of
    LLVM static archives and a 267 MB Qt WebEngine lib.
  - Samples over 20 s showed the read position cycling through the library list and wrapping
    back to the start, i.e. repeated full passes rather than one linear sweep.
  - Over 13+ minutes: zero cache writes, zero artifacts added, log frozen at 1693 lines.
  - `strace -c`: ~93% of time in `read`, thousands of openat/close cycles across /usr/lib64.

Reproduced identically with `--linker=mitts` and without it. By contrast the same slint build
under plain cargo, same RUSTFLAGS, compiles and links normally.

## What actually triggers it (directive matrix)

Five synthetic zero-dependency crates, each with a 90 s cap, same RUSTFLAGS
(`-C linker=clang -C link-arg=-fuse-ld=wild`). Only the build-script directives differ:

| case | build-script directives | result |
|---|---|---|
| e0 | `rerun-if-changed=build.rs` (control) | OK, binary |
| e1 | `-L /usr/lib64` + `-l fontconfig` + `rerun-if-changed=/usr/lib64` | **STALL** |
| e2 | `-L /usr/lib64` + `-l fontconfig` (no `rerun-if-changed`) | OK, binary |
| e3 | `rerun-if-changed=/usr/lib64` only | **STALL** |
| e4 | `-L` + `-l` + `rerun-if-changed` on a 1-entry dir | OK, binary |
| e5 | no build script; `RUSTFLAGS` `-L /usr/lib64 -l fontconfig` | OK, binary |
| e6 | build script emits only `-l fontconfig` | OK, binary |
| e7 | `rerun-if-changed` on a dir holding a symlink *into* /usr/lib64 | OK, binary |

So the trigger is precisely **`cargo:rerun-if-changed` pointing at a huge directory**. Mitts
fingerprints it by reading every file in it, and the cost scales with directory size. It is NOT:

- the `-L /usr/lib64` link-search directive (e2 and e5 pass with it),
- `-l fontconfig` library resolution (e5 and e6 pass),
- symlink traversal (e7 passes despite a symlink into /usr/lib64, so it is directory size,
  not following links).

The `yeslogic-fontconfig-sys` build.rs is the source. Its own comment says why the watch exists
(it wants to rerun when a versioned link dir such as a Homebrew Cellar disappears):

```rust
let library = pkg_config::find_library("fontconfig").unwrap();
// Rerun when a versioned link dir (e.g. a Homebrew Cellar) is removed.
for dir in library.link_paths.iter().filter(|d| d.exists()) {
    println!("cargo:rerun-if-changed={}", dir.display());
}
```

On a stock Fedora riscv64 install `pkg-config` reports `libdir=/usr/lib64`, so the watch lands on
the 4.2 GB system library directory and mitts stalls. cargo handles the identical directive fine,
so the divergence is in how the two tools cost a directory watch.

## Workarounds (both verified, 2026-12-13)

**A. `PKG_CONFIG_PATH` shim - keeps normal dynamic linking.** Point pkg-config at a private
`.pc` file whose `libdir` is a small directory. The build script then emits only small paths:

```
cargo:rustc-link-search=native=/mnt/rust-ramdisk/pkgconfig-shim/lib
cargo:rustc-link-lib=fontconfig
cargo:rerun-if-changed=/mnt/rust-ramdisk/pkgconfig-shim/lib
```

The 7-unit repro then builds under mitts in about 1 s and links a real binary:

```sh
PKG_CONFIG_PATH=/path/to/shim:/usr/lib64/pkgconfig mitts build -v --release
# ✨ release profile completed in 1.21s (2 compiled, 5 from the cache)
```

This is the preferred workaround because nothing about the link semantics changes.

**B. `RUST_FONTCONFIG_DLOPEN=1` - changes runtime behavior.** In that mode the build script emits
only `cargo:rustc-cfg=feature="dlopen"` and no directives at all, so there is nothing huge to
fingerprint:

```sh
RUST_FONTCONFIG_DLOPEN=1 mitts build -v --release -j 4
# ✨ release profile completed in 7.14s (7 compiled)   -> linked binary produced
```

Slint exposes this as a first-class feature. In `internal/common/Cargo.toml`:

```
fontconfig-dlopen = ["fontique?/fontconfig-dlopen"]
```

so `--features fontconfig-dlopen` reaches it without a raw environment variable. Note this makes
fontconfig load via `dlopen` at runtime instead of being linked, which is a real behavior change,
so prefer workaround A for anything that ships.

**Suggested mitts fix:** fingerprint `rerun-if-changed` directories cheaply. Cargo's own approach
is mtime-based rather than content-hashing. A size/count guard on watched directories, or memoizing
the fingerprint per path per session, would avoid turning one build-script watch into a repeated
4.2 GB read.

Environment: Fedora 45 riscv64 (Milk-V Titan), `/usr/lib64` = 4.2 GB, 4933 `.so` + 239 `.a`.
Reproducible with slint v1.19.1: `mitts build -v --release -j 8
-p slint-compiler -p slint-lsp --exclude i-slint-backend-qt` (no shim).

## A dead end worth recording

An earlier draft of this report claimed the scan came from `cargo:rustc-link-search=native=/usr/lib64`
being hashed at each link step. That was wrong, and the matrix above disproves it (e2, e5 pass with
that exact directive). Two things were also mis-stated and are corrected here:

- I first thought the stall was specific to `--linker=mitts`. It is not. My 90-second counter-probe
  simply timed out before reaching the first link step.
- A shim I tested appeared to fail with a stall, but that run overlapped a leftover stalled mitts
  process sharing `~/.cache/mitts`. Kill stray mitts before timing anything; concurrent runs
  produce phantom stalls.

## Result at full slint scale (2026-12-13)

With the empty `PKG_CONFIG_PATH` shim plus the Bug 1 and Bug 2 workarounds, slint v1.19.1 now
builds end-to-end under mitts, which it previously could not:

```
mitts build -v --release -j 8 -p slint-compiler -p slint-lsp --exclude i-slint-backend-qt
✨ release profile completed in 898.93s (479 compiled, 107 from the cache)   0 errors
```

- Passes the `stage_fontconfig_sys_*/build_script_build` line that froze both earlier runs.
- `slint-compiler` and `slint-lsp` 1.19.1 produced; LSP `initialize` returns the same 14
  capabilities as the cargo-built binary.
- Codegen is byte-identical to the cargo-built `slint-compiler` on the project's `mainwindow.slint`
  (732253 bytes each).
- 898.93s vs 1073s for the cargo recipe, about 16% faster on this 8-core riscv64 box.
- One difference: the mitts binary carries ~10.2 MB of `.debug_*` that the cargo one does not
  (64.6 MB vs 54.6 MB on disk); code plus data sections are the same. Not a correctness issue.

## Constraint: `--linker=mitts` is incompatible with `-C linker=clang`

```sh
RUSTFLAGS="... -C linker=clang -C link-arg=-fuse-ld=wild" mitts build --linker=mitts
#   x --linker=mitts conflicts with the rustc linker option `linker=clang`
```

Mitts aborts before planning anything. Using the built-in linker requires dropping the
`-C linker` / `-C link-arg` flags (clang still builds the C/C++ side via `CC`/`CXX`). The help
text also scopes `--linker=mitts` to "native Linux x86-64 or Apple Silicon executables" while this
host is riscv64, so riscv64 support looks incidental rather than intended.
## Finding: `--linker=mitts` silently overrides the configured linker to gcc + bfd

On this host, adding `--linker=mitts` (with `-C linker=clang -C link-arg=-fuse-ld=wild` removed,
as required) reports:

```
linker: /usr/lib64/ccache/gcc (gcc (GCC) 16.2.1 20260819 (Red Hat 16.2.1-2)) with bfd (mitts-link 0.1.0)
linker: cc (cc (GCC) 16.2.1 20260819 (Red Hat 16.2.1-2))
```

So it went back to the system gcc driver and bfd, not the wild linker the rest of the toolchain
is configured for. There is no flag to keep `-fuse-ld=wild` while using `--linker=mitts`, because
that combination is rejected outright (see the conflict note above). If the intent of
`--linker=mitts` is to exercise mitts-link, it should probably say so and warn when it discards a
user-specified linker instead of silently substituting one.

Both routes produce functionally identical results here, so this is not a correctness problem, just
a surprising one:

| route | time | result |
|---|---|---|
| mitts + clang/wild (no `--linker=mitts`) | 898.93s (479 compiled, 107 cached) | 0 errors, binaries OK |
| mitts + `--linker=mitts` (gcc/bfd) | 814.72s (435 compiled, 151 cached) | 0 errors, binaries OK |

Do not read the ~84s as a mitts-link speed win: the second run inherited a partially warm cache
from the first (151 vs 107 cache hits), so the unit counts differ. The codegen from both
`slint-compiler` builds is byte-identical to the cargo-built one, and `libfontconfig.so.1` appears
in `DT_NEEDED` for both, confirming the empty-directory `PKG_CONFIG_PATH` shim did not break
linkage at full slint scale.

## Consequence: the `--linker=mitts` binary is much harder to debug

The rucd-editor binary from `--linker=mitts` and the one from clang + wild both run correctly and
both dynamically link `libfontconfig.so.1`, but they are structurally very different:

| | clang + wild | `--linker=mitts` (gcc + bfd) |
|---|---|---|
| size | 37,463,664 B | 25,740,272 B |
| section headers | 41 | 21 |
| named `.text` / `.rodata` / `.data` / `.bss` | present | absent |
| `.symtab` | present | absent (only `.dynsym`) |
| `.debug_*` | 6 sections | 0 sections |
| `.note.gnu.build-id` | present | absent |
| `.comment` | present | absent |
| `.text` size | 0xbf8e4a (~12.5 MB) | no such section |
| dynamic symbols via `nm -D` | 183 | 183 |

Code and data are not lost, they are merged into one `R E` `LOAD` segment without per-section
headers, so the program runs fine and is simply unreadable to section-oriented tools. `objdump -d`
falls back to the few executable-named sections it can find and yields ~715 lines instead of
walking the whole image, `nm` without `-D` has no static symbol table to read, and the absence of
`.symtab` plus `.debug_*` removes the normal starting point for a `gdb`/`perf` session. The 183
matching dynamic symbols are why the binary still runs and still resolves `libfontconfig.so.1`.

This is an argument for clang + wild as the default recipe on this board even setting the policy
question aside: `--linker=mitts` costs debuggability, and it only reaches mitts-link at all by way
of gcc.

## Workaround: use clang as the driver and mitts-link as the backend

The gcc dependency is not inherent to mitts-link, only to `--linker=mitts`. Because clang resolves
`-fuse-ld=<name>` to a `ld.<name>` binary on `PATH`, mitts-link can be reached with no gcc in the
tree at all:

```sh
-C linker=clang
-C link-arg=-fuse-ld=mitts
-C link-arg=-Wl,--hash-style=sysv
-C link-arg=-Wl,--build-id=none
```

with a symlink `ld.mitts -> ~/.cargo/bin/mitts-link` on `PATH`. Two of those flags are forced by
hard errors rather than preference: mitts-link only implements SysV `.hash` and rejects
`--build-id`, so a build-id-bearing link fails. `shim/install-ld-mitts.sh` in the kit creates the
symlink and probes it; a small probe crate links with `gcc-family execve: 0`, `ld.mitts execve: 1`.

This path is proven on a probe crate, not yet on the full 516-unit rucd-editor build, so it is
documented as available rather than recommended.
