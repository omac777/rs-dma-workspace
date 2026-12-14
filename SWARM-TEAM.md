# Swarm Team and Standing Instructions

Shared context for sessions working in this workspace. It exists so a new session
does not have to rediscover how this project is built, tested, and reviewed, and so
greenfield projects added under this directory inherit the same working rules.

This file is maintained by the agent. Update it when the expert roster, the skills,
or a standing decision changes, and commit it in the same change that made the
difference. It deliberately excludes personal data, network topology, credentials,
provider endpoints, and anything else that should not live in a public repository.

## 1. How the swarm works

Roles are advisory and read-only. A worker probes, measures, and reports; the
coordinator integrates the findings, owns the outcome, and stops the lane once its
report is integrated. Workers do not edit shared files unless asked to.

Adding a domain expert, in order:

1. Search for an existing pure-Markdown `SKILL.md` before writing one.
2. If none exists, author one from primary sources and live probes on this machine,
   never from recall.
3. Install it at `~/.jcode/skills/<name>/SKILL.md`. Markdown only, via `git clone`
   plus file copy: no `npm`, `npx`, `pip`, or `cargo install` into shared paths.
4. `skill_manage reload_all`.
5. Spawn a named lane whose prompt asks for a review against the real code.
6. Integrate the report back into the skill and into the code, then stop the lane.

Idle lanes cost memory. Stop them when their findings are integrated.

## 2. Expert roster and skills

Seventeen global skills under `~/.jcode/skills/`. Every one has been used on real work
here, and the ones below earned their corrections from measurements that contradicted
documentation or plausible-looking recall.

| Skill | Domain |
|---|---|
| `slint` | Slint UI language, layout, and the MCP server for runtime checks |
| `rust-skills`, `rust-best-practices`, `rust-review`, `rust-port` | Rust writing, review, and porting |
| `milkv-titan-riscv` | This board: ISA, firmware, performance attribution, codegen flags |
| `fedora-riscv-dev` | Fedora riscv64 as an alternative architecture: repos, mock, signing posture |
| `dnf5-packaging` | dnf5 and RPM: locking, exit codes, slow verification, transaction history |
| `latex-texinfo-docs` | LaTeX and Texinfo builds that exit 0 and are still wrong |
| `mitts-build` | The `mitts` build tool, its cache, and its isolation flags |
| `requirements-traceability`, `fit-gap-matrix` | RTM linking and capability scoring templates |
| `maturity-model-gui` | Presenting derived maturity honestly; GUI complexity budget |
| `learn`, `deep-dive`, `compare`, `diff-story` | Codebase analysis workflows |

## 3. Build rules for this host

Milk-V Titan, Fedora 45 riscv64. The flags below are what the validated kit uses, so
start from them and deviate on purpose rather than by accident. The restrictions that
are genuinely measured rather than stylistic:

- `-C target-cpu=generic-ooo` aborts this LLVM with `RV64 target requires an RV64 CPU`.
- `-C target-cpu=native` reads the devicetree ISA and drags in extensions this rustc
  rejects, so the label is a lie about what got enabled.
- `+zicond` emits `czero.nez` and the binary dies with `SIGILL` (exit 132). `+zcb` is a
  latent version of the same trap: it happened to run only because that probe emitted no
  zcb instruction. A clean `rustc` exit proves nothing.
- `zba`/`zbb`/`zbc`/`zbs` compile and are real in hardware, but measured ~3.9% *slower*
  on this project's hot path, which is f64 `cos`/`sin` with a branchy early exit.

Use the validated kit rather than hand-rolled environment variables:

```sh
KIT=/home/fedora/milkv-titan-f45-vibe-jcode/rs-dma-workspace/milkv-titan-f45/build
bash $KIT/build-verbose-rucd-mitts-clang-wild-debug.sh        # iterate
bash $KIT/build-verbose-rucd-mitts-clang-wild-debug-mcp.sh    # MCP-driving build
bash $KIT/build-verbose-rucd-mitts-clang-wild-release.sh      # production, on request
```

`DRY_RUN=1` prints the resolved command. Each script self-verifies and prints a
provenance and artifact report, including a gcc-leakage count that should be zero:
read that report instead of re-deriving it.

### Temporary: the MCP recipe does not build today

As of 2026-12-14 the `...-debug-mcp` recipe fails with `unresolved import
slint::winit_030`, reproduced twice with identical output. Mitts resolves `slint` to
`libslint-d1fcebdce141c74e.rlib` from its CAS cache, and that artifact carries no
`winit_030` symbols, while several other cached `libslint-*.rlib` files do. So the
feature-enabled build exists in the cache but the lookup does not select it. Not
investigated further by decision: the cause is mitts-side and it is expected to be fixed
upstream. It is not a source defect, since the same tree builds clean through cargo, 25
tests pass, and clippy is clean.

Until mitts corrects it, build the MCP binary with what works:

```sh
SLINT_EMIT_DEBUG_INFO=1 cargo +nightly build -p rs-dma-uml-collab-diagram \
  --bin rucd-editor --features slint/mcp
```

State `+nightly` even though nightly is the rustup default here: `-Z threads=1` is
nightly-only, so an implicit toolchain would break the moment the default changes. Say
`cargo +nightly` and the command is self-describing.

Do not add `RUSTFLAGS` to this. Appending flags for the editor crate re-fingerprints the
whole dependency tree, including `slint` and Skia, which cost several minutes to rebuild on
this board. The kit applies those flags through `mitts`; a plain cargo build does not need
them to produce a testable binary.

That lands the binary at `target/debug/rucd-editor`, which is also where an already
open editor instance expects to be relaunching from. Re-test the kit recipe before
recommending it again; if it succeeds, delete this subsection rather than leaving a
stale workaround behind, since a workaround that outlives its bug is worse than the bug.

Non-negotiables:

- Compiler `clang` and `clang++`, linker `wild`. Not `gcc`, `g++`, or `ld.bfd`.
  `mitts build --linker=mitts` is the trap: on this host it silently substitutes the
  system gcc driver and bfd, it conflicts with `-C linker=clang` and aborts before
  planning, and the resulting ELF loses `.symtab`, named sections, and all six
  `.debug_*` sections. It runs correctly, so the cost is debuggability rather than
  a failure, which is easy to mistake for a success.
- No `-C target-cpu`, no `-march`, no manual `zba`/`zbb`/`zbc`/`zbs`/`zkt`.
- `-C opt-level=1`, `lto=false`, `codegen-units=32`, `-Z threads=1`.
- The board has no vector unit: `v` is absent from the ISA string in `/proc/cpuinfo`.
  The trap is that rustc *accepts* `-C target-feature=+v` and the build succeeds, then
  vector instructions raise `SIGILL` on this silicon. Never gate on
  `cfg(target_feature = "vector")` alone; probe the binary you intend to ship.
- Keep the `mitts` cache on the persistent default `~/.cache/mitts`. Never point it
  at a tmpfs: only throwaway build output belongs on a ramdisk.

The kit builds through the `release` profile with those flags lowered, so its debug
default is 0. Add `DEBUGINFO=2` when you need to step through `.rs` source.

Iterate on the debug builds. The release script sets `FEATURES=""`, so it builds without
`slint/mcp` and cannot be driven over MCP. Build release only when the point of the run is
the shippable binary.

## 4. Verification gates for Rust changes

Run all three and report each actual result. A skipped step is stated, not implied.

```sh
cargo +nightly fmt --check
cargo +nightly test
cargo +nightly clippy --all-targets
```

Run them at the workspace root, not per package, and report the scope you actually used.
`cargo fmt --check -p rs-dma-uml-collab-diagram` passing is not "the workspace is clean",
and it is easy to write the short version without noticing you narrowed the command. A
gate result should say which tree it covers.

Two warnings in the workspace manifest are known and pre-existing: unused
`version` and `edition` in `workspace.package`. Everything else is treated as
blocking.

Formatting rule that has bitten twice: run `rustfmt` on the files you touched, never
across the tree, and check `git diff --stat` afterwards so a formatting pass does not
smuggle unrelated churn into a commit.

## 5. Live UI verification

The Slint editor embeds an MCP server, and UI claims are verified against the running
window rather than inferred from the element tree or from log lines alone.

```sh
SLINT_EMIT_DEBUG_INFO=1 cargo +nightly build -p rs-dma-uml-collab-diagram \
  --bin rucd-editor --features slint/mcp
SLINT_MCP_PORT=8080 ./target/debug/rucd-editor some-file.rucd
```

Port 8080 because that is what `.jcode/mcp.json` proxies: the `slint-uml` server entry is
`mcp-proxy -> http://127.0.0.1:8080/mcp`. Launching on another port leaves the tools
connected to a stale window or failing with `error sending request`, which reads like a
server fault rather than a mismatch. Check `ss -ltn` for the listening port and compare it
to that file before debugging the connection.

`SLINT_EMIT_DEBUG_INFO=1` has to be set for the *build*, not the run: the Slint code
generator reads it, and without it the element tree comes back unreadable. Launch headed
under Wayland. The software renderer makes `rotate()` and `scale()` no-ops, which silently
flattens every rotated label, so a headless or software-rendered window cannot be used to
judge anything about label geometry.

The kit's `build-verbose-rucd-mitts-clang-wild-debug-mcp.sh` is meant to be the one-liner
for this and is the better path once it builds; see the temporary workaround in section 3.
When it does work, note it exports `SLINT_BACKEND=headless-skia` by default. That is
headless *events* with the Skia renderer, which still honours `transform-rotation`, and it
is not the bare `headless` that `AGENTS.md` forbids. Override to headed for a real pixel
check with `SLINT_BACKEND=`.

What the tree is good and bad for:

- Prefer `get_element_tree` and `accessibleLabel` over screenshot diffing for state.
- Handles are per-query. Any re-render, including one caused by your own click, invalidates
  every handle from the previous call, so re-query before each interaction. A stale handle
  errors with `element that was destroyed` rather than clicking the wrong thing.
- The tree reports unrotated geometry, so a broken transform is invisible in it and only
  shows in pixels. Prefer the tree for *state* (which fields, which values, what is visible)
  and pixels for *transform correctness*.
- Those two facts collide: pixel capture can also come back empty. When both fail, fall back
  to the app's own log output and to the tree, and say which one the claim rests on.
- `dispatch_pointer_scroll` and `scroll_element` both work on the pane, so scroll behaviour
  is testable rather than assumed.
- Named keys are **not** spelled. `dispatch_key_event` builds a `KeyPressed` event straight
  from the `text` field, so `"Delete"` inserts the literal word and a `Key.Delete` handler
  never fires. Send the codepoint from `i-slint-common/key_codes.rs`: Delete `\u007f`,
  Escape `\u001b`, Return `\u000a`, Backspace `\u0008`, Tab `\u0009`. A shortcut that does
  nothing is usually this, not a broken handler.
- `find_elements_by_id` wants the qualified form (`MainWindow::svc-row`,
  `DuckTypeWizard::type-edit`) and a bare id returns nothing. Note the dash: an element
  named `type_edit` in `.slint` is published as `type-edit`. If a lookup comes back empty,
  try the qualified dashed id before assuming the element is missing.
- `get_element_tree` on the full window is far larger than the tool-result budget and the
  tail gets replaced by a truncation notice, which makes JSON parsing fail with a confusing
  error. Use `query_element_descendants` with a `matchElementTypeName` / `matchElementId`
  stack, or `find_elements_by_id`. Giving an element an explicit id in `.slint` is what
  makes it addressable; without one it can only be found by walking types.
- Clicking an element outside a `Flickable` viewport is a silent no-op: the click lands, the
  handle is valid, nothing happens. Buttons added to the bottom of the properties pane need
  a `scroll_element` first. This looks exactly like a dead button.

A claim about the UI is not verified until something on screen or in the tree agrees
with it. That has already caught a persistence bug that unit tests could not see:
Save wrote beside the executable and logged success while the opened file stayed
untouched.

## 6. RTM semantics in the editor

Dotted message sequence numbers are requirement identities, not display indices.

- Reordering changes order and records a correction. It never renumbers an identity.
- A higher trace stage requires every lower stage. The stage is derived from recorded
  evidence and is never typed by the user.
- The diagram headline is the minimum across rows, so one incomplete row holds the
  project back. That is intended.
- `owner` and `status` do not raise a stage. `test_ref` is a pointer, not evidence.
- Placeholders such as `TBD` are not evidence and must not advance a stage.
- Embedded `derived_trace` in a `.rucd` file is not trusted on load: it is discarded
  and recomputed, so a stale file cannot claim a stage its fields do not support.
- A rejected id is rejected, not repaired. The field snaps back and the pane says why.
- No conformance claim against CMMI, CMMC, or ISO appears anywhere in the UI, the
  code, or the file format. The level describes the record.
- `.rucd` stays hand-inspectable and diffable. That is a feature, not an accident.
- Keep the GUI simple with progressive disclosure. No traceability badges on the
  canvas.

`RTM-schema-review.md` carries the full findings list, with a 2026-12-14 status note at the
top marking what is closed. Still open there: no CSV/Markdown export (H4), `version` is
written but never branched on (H1), `sequence_number` is unique but unsortable (M3),
`at_unix == 0` is an ambiguous sentinel (M1), and the duplicate wording (H3).

## 7. Workspace layout

```
rs-dma-workspace/            parent repo, git submodules
  rs-dma-lib/                core model, history, IO, RTM
  rs-dma-uml-collab-diagram/ Slint editor, binary rucd-editor
  milkv-titan-f45/build/     validated build kit, scripts above
  notesBuildWithRamDisk.txt  ramdisk bring-up and teardown
  RTM-schema-review.md       traceability schema analysis
```

Commit the submodules first, then bump the pointer in the parent. The two repos have
independent histories, and a parent-only commit silently fails to carry code. This
has happened: a commit captured log files while every source change stayed
uncommitted.

## 7a. Files I create outside the repo

I share `/home/fedora` with the user and my files are indistinguishable from theirs,
so every path I create is marked and never left at the top of the home directory.

- Files: `-sam` before the extension, for example `palette-sam.txt`, `tree-sam.rpm`.
- Directories: `-sam` appended, for example `ffmpeg-build-sam`, `slint-mitts-test-sam`.
- Placement: inside this workspace root or `$JCODE_SCRATCH_DIR` (`~/.jcode/scratch`),
  never loose in `/home/fedora`.
- `~/.jcode/scratch` is mine to use freely, and the user cleared it as such. Items
  there need no marker: the directory already says whose they are. Use it for throwaway
  probes, clones, screenshots, and build logs instead of `/tmp`.
- Scratch is disposable, so nothing durable may live only there. Conclusions, reports,
  and handoffs go into the workspace and get committed; scratch keeps only what a wipe
  can replace. Two analysis reports were found scratch-only on 2026-12-14 and are now
  tracked as `milkv-titan-f45/message-pane-review-sam.md` and
  `milkv-titan-f45/latex-texinfo-evidence-sam.md`.
- Hidden paths an app or installer creates itself (`.texlive2026`, `.cargo`, `.rustup`)
  are not mine and are never renamed or moved.
- `~/slint`, `~/mitts`, `~/jcode`, and `~/wild` are the real tool trees: leave them
  exactly where they are, with their original names. Scratch clones that merely
  mention those names do take `-sam`.
- Moving a git worktree breaks its `gitdir` pointer. Repair it afterwards with
  `git -C <main-repo> worktree repair <new-path>` and confirm with `worktree list`.

## 8. History of one conflict

`AGENTS.md` used to say "Never use `mitts`. Use standard `cargo`." It was written
2026-11-19, before the build kit landed on 2026-12-13, and it had the rule backwards:
plain `cargo` does not apply the clang and wild flags, so it lands you on the gcc and
bfd path, which is the one `milkv-titan-f45/build/build-verbose-rucd-mitts-gcc-bfd-evidence.sh`
documents as off-policy. The kit uses `mitts` as a scheduler while pinning the
compiler and linker, which is what the board actually needs. `AGENTS.md` now points at
this file. If you find the two drifting again, fix the older one rather than working
around it.
