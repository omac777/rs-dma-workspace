# RUCD RTM: Design Advice + Persistence Schema Review

Date: 2026-12-13 ~23:02 (this session) · Lane: rtm advisor (Jcode)
Subject: the uncommitted RTM work in `rs-dma-lib` (`diagram.rs`, `history.rs`, `io.rs`) and
`rs-dma-uml-collab-diagram` (`main.rs`, `mainwindow.slint`), judged against the
`requirements-traceability` practice (Req ID → design → config → test → result → sign-off).

Method: read the diff and every call site, then drove the real `rs-dma-lib` code from a throwaway
probe crate (dependency by path) to measure file size, reorder diff churn, load tolerance, and the
report invariants. Every number and error string below is observed. This lane changed no source
file; the only artifact it wrote is this document.

**The tree moved under this review, a lot.** The RTM design was refactored mid-flight
(`trace_snapshot` → `derived_trace`, `TraceLevel` → `TraceStage`, `at_level` → `blocking_rows`) and
three of my original findings were fixed while I was measuring them. Then a trace authoring UI and a
guarded renumber landed in the last few minutes, which retired the single biggest gap I had. This
version reflects the tree at 23:02 and says which earlier findings are now closed, because the
advice that matters has shifted: the schema is nearly finished, and what is left is one structural
decision about derived data plus a set of cheap hardening items.

Verification at 23:02:

```
cargo check   --offline --workspace --all-targets   clean (2 dead_code/manifest warnings, see S1)
cargo test    --offline --workspace                 90 passed, 0 failed
cargo clippy  --offline -p rs-dma-lib --all-targets 1 new lint (S1)
```

---

## Status update: 2026-12-14

The tree moved again after the snapshot above, so this section records what changed. The
findings below are left as written for the record; check here before acting on one.

Closed the next day, each verified against the source rather than against this document:

| Finding | What closed it |
|---|---|
| **B1** `derived_trace` read by nothing, able to make a file unopenable | Now ignored on read and recomputed. `io.rs:68` says so, and a stale file can no longer claim a stage its fields do not support. |
| **H2** Placeholder text buys a full stage | `filled()` (`diagram.rs:284`) denylists `tbd`, `todo`, `n/a`, `na`, `none` and short strings, with the reasoning written down at the call site. |
| **H5** Non-canonical spellings defeat uniqueness | Caught on the write path instead of canonicalised on read: `parse_sequence` (`main.rs:510`) rejects a leading zero outright, so `01` and `1` can never both be accepted. |
| **H6** `elicited_id` written but never read | `find_by_citation` (`diagram.rs:568`) resolves through `canonical_spec_number`, so a citation written `1. 02` finds its row. |
| **M2** Rejected renumber reverts with no visible error | Rejection banner plus the selection-change reset in editor commit `b28373e`. |

Still open, and still worth the original reading:

- **H1** `version` is written and defaulted but branched on nowhere: `grep '\.version'` finds
  no reader in `io.rs` or `main.rs`.
- **H3** The pane still says "requirement identifier(s) shared" (`main.rs:783`), which reads as
  a trust problem rather than a count of untrustworthy rows.
- **H4** No CSV or Markdown export; the matrix still cannot leave the tool.
- **M1** `at_unix == 0` remains an ambiguous sentinel with no handling for it.
- **M3** `sequence_number` is still a `String` (`diagram.rs:136`), so it is unique but not
  sortable.

Also fixed here, which this review did not cover: the message pane overflowed vertically and
horizontally at normal sizes, leaving Apply unreachable. Now a `Flickable` viewport with a
clip and a fitted button row, in editor commit `d0db9e8`.

Deleting a requirement and undoing it no longer disturbs the sequence. `Action::DeleteMessage`
carried only the message, and the undo appended it, so undoing a delete did not restore the
diagram: it left the same set of rows in a different order, with the restored requirement at the
bottom instead of back on its own row. The rows shifting up on delete is inherent and correct;
reversing the delete was supposed to undo that, and did not. The action now carries the index the
row occupied (`rs-dma-lib` `e48905f`) and undo inserts there, which is the same invariant the
reorder work protects: order is identity-adjacent, not cosmetic. Verified live on 2026-12-14 -
delete rows 1 and 2, two undos, both back on their own rows. Editor commit `d87281e`.

---

## 1. Closed since my first pass: these were real, and the fixes are right

Worth confirming rather than skipping, because each was a genuine design bug and the fix for each
shows the intent was understood, not just patched.

- **Reorder undo/redo is a true inverse.** `Action::ReorderMessages` carries `moved_id` + `revision`;
  the push site takes the `Option<TraceRevision>` returned by `record_reorder` and refuses to record
  a history entry without it; undo calls `remove_reorder`, redo calls `add_reorder` with the stored
  revision verbatim, so redo does not restamp history. That was the exact corruption the new fields
  existed to prevent, and it is gone.
- **`drop_reorder`'s position matching (unsound) is replaced by `remove_reorder`'s by-value match from
  the newest end**, with the reason documented: the same requirement can legitimately hold two
  identical entries, and a plain pop would remove whichever happened to be last.
- **`at_level` (a tautology, always equal to `total`) is now `blocking_rows` /
  `blocking_requirement`**, gated on `stage == report.stage`. A named blocker is the thing that makes
  a minimum-based headline usable instead of demoralising, and the GUI renders it that way in both
  the per-message line and the diagram headline.
- **The self-declared top rung was deleted, for a better reason than mine.** `TraceStage` stops at
  `Tested`; a rung gated on `owner` + `status` "could be reached by typing two short words - a
  self-declared score wearing a derived label". `owner` and `status` are now explicitly documented
  as user-asserted and stage-neutral, and `stage_is_derived_from_recorded_references_only` pins it.
- **Naming discipline.** `TraceStage`, with the CMMI objection written down: a maturity level is the
  outcome of a formal appraisal and this tool performs none. `derived_trace` says what it is. The log
  line refuses `L{n}` notation for the same reason. That is schema-as-communication done properly.
- **`elicited_id` is now live and correct.** This was my "dead field with a promise attached"
  finding; it is now written by the renumber path (`main.rs:1704`, set once, never overwritten) and
  covered by `elicited_id_is_recorded_once_and_never_overwritten`. The alias story now has the event
  that fills it.
- **A trace authoring path exists.** This was the largest gap: nothing a user could do filled any
  record, so every real diagram was pinned at stage 0 forever. `on_apply_message_edit` now reads six
  trace inputs plus a next-step field, `mainwindow.slint` renders them, and the design of that UI is
  better than what I proposed: one "the field that would raise this stage" input, pre-filled with the
  current value, plus the other six behind a disclosure toggle. That targets the actual task (move
  this row up one stage) without dumping a blank six-field form on every click.
- **Guarded renumber landed, and it rejects rather than repairs.** `parse_sequence` validates,
  `sequence_is_free` enforces diagram-wide uniqueness, a rejected edit prints why and re-renders
  without mutating, and an unchanged id is skipped so no spurious history entry is written. Moving
  the id into the citation-bearing field while refusing silent renumbering is the right call, since
  other documents cite those numbers.
- **Whitespace hardening** in `filled()`, and `next_step()` turning the grade into "the one next
  thing to record", which is the difference between a metric people act on and one they switch off.
- The two build breaks I found at 22:51 (stale `msg_trace_level` in `.slint`, `report.level` in
  `main.rs`) are fixed. I reported them as P0 and they were closed inside two minutes.

---

## 2. One structural finding

### B1 `derived_trace` is persisted, read by nothing, and it is the only part of the schema that can make a file unopenable

Status unchanged through every revision of the schema, so this is the one item I would settle before
anything else ships.

`grep derived_trace` across lib, tests and GUI: the field declaration (`diagram.rs:423`),
`TraceReport::default()` in `new()` (`:435`), and the write in `io.rs:22`. It is recomputed on every
save and read back by nothing. Its own doc comment is explicit that the messages are the source of
truth and "old files simply load it empty".

`#[serde(default)]` on the field covers *absence* only. `TraceReport`, `TraceCoverage` and `TraceRow`
have required fields, so a present-but-partial or differently-shaped blob is parse-fatal for the
whole diagram. Measured with `load_project` against a file this build writes, one mutation at a time:

| `derived_trace` in the file | Result |
|---|---|
| key absent (any pre-RTM `.rucd`, incl. `testumldiag12.rucd`) | **OK** |
| exact output of this build | **OK** |
| unknown extra key inside the blob | OK (`deny_unknown_fields` correctly absent) |
| `{}` | FATAL `missing field \`stage\` at line 3` |
| `null` | FATAL `invalid type: null, expected struct TraceReport` |
| blob minus `rows` | FATAL `missing field \`rows\`` |
| one `rows[]` entry minus `stage` | FATAL `missing field \`stage\` at line 37` |
| `coverage: {"total":9}` | FATAL `missing field \`with_source\`` |
| `distribution` with 5 slots (this blob's shape ~70 min ago) | FATAL |
| `distribution` with 3 slots | FATAL `invalid length 3, expected an array of length 4` |
| `stage: "Unrecorded"` (PascalCase, before `rename_all` existed) | FATAL `unknown variant` |
| `stage: "accepted"` (from the deleted `TraceLevel`) | FATAL `unknown variant` |

The per-message `trace` block does **not** have this problem: every `Traceability` field defaults, and
a message with no `trace` key at all loads (verified against a hand-stripped 9-message file). So the
fragile part of the change is precisely the part that carries no information the application needs.

The empirical case is stronger than the theoretical one, because I watched it happen. In the ~70
minutes this review ran, that blob changed shape three times: `trace_snapshot` with PascalCase
`"level":"Unrecorded"` and a 5-slot distribution, then `derived_trace` still PascalCase, then
`derived_trace` with lowercase `stage` and a 4-slot distribution. Every file a developer saved in the
middle window now refuses to open on this build, with no migration and no version gate to catch it.
That is the standard failure mode of persisted derived state: it has to be migrated every time the
derived type changes, and nothing here does.

And `io.rs:27` is a non-atomic `fs::write` that truncates in place, so an interrupted save produces
exactly the present-but-partial blob in the upper half of that table. Measured directly: a
half-written file fails with `EOF while parsing a value at line 161`.

Cost, measured on a 9-message probe with bare trace blocks (the only shape reachable without
entering data):

| Shape | Bytes | Delta |
|---|---|---|
| pre-RTM shape (no `trace`, no blob) | 1 780 | baseline |
| + per-message `trace` blocks | 3 733 | +1 953 |
| + derived blob (what ships) | 7 100 | +3 367 |
| **total RTM overhead** | | **+5 320 = +299%** |

The blob is 53% of the non-blob file at n=9 and holds roughly that share as the diagram grows
(48% at n=50, 47% at n=200, 38.6 KB of derived data in an 81 KB file). Reorder diff churn, 200
messages, swapping two adjacent rows: **10 changed lines with the blob, 6 without**, out of 6 435
lines. Constant amplification, because the rows region shifts. Every order correction rewrites the
whole matrix, so `.rucd` files in git bury a two-row human change under derived output.

Recommendation, same as my first pass, now the only structural call left:

1. **Preferred: stop persisting derived data.** Drop the field, keep `trace_report()`, and emit the
   matrix where it is actually consumed, as a CSV or Markdown export (or a `.rucd.trace.md` sidecar).
   That deletes the size cost, the churn amplification and the entire fragility table in one move,
   and it serves the stated motivation ("the reader who opens the file in a text editor or diffs two
   revisions") *better*, because an export can be regenerated at will and cannot contradict the
   diagram it describes. A blob that can disagree with its own source is worse than no blob for an
   auditor, which is the audience the field cites as its justification.
2. **If it stays, make it fully tolerant, not partly:** `Option<TraceReport>`, `#[serde(default)]` on
   every field of `TraceReport`, `TraceCoverage` and `TraceRow`, and a catch-all so an unrecognised
   `TraceStage` spelling degrades instead of killing the file. `#[serde(default)]` on the outer field
   alone closes only the absent-key row.
3. **Either way: make the write atomic** (`write <name>.rucd.tmp` in the same directory, then
   `fs::rename`). That is worth doing regardless of B1, and it is a four-line change.

Note the asymmetry that makes this easy: dropping the field costs no functionality, because no
reader exists to update.

---

## 3. Remaining findings

### H1 `version` is written, checked by nothing, and already mislabels content

`RucdProject::new` stamps `"2.1"` (`diagram.rs:430`); `load_project` and `save_project` never inspect
it, and `grep "\.version"` over lib and GUI finds no reader. `save_project` preserves whatever the
loaded file said, so a 2.0 fixture that gains a message comes back labelled `2.0` while carrying a
current-shape `derived_trace`. Separately, `version` has no `#[serde(default)]`, so a file missing
that key fails to load outright (measured: `missing field \`version\``) even though nothing would use
the value if it were there. Given B1 wrote three incompatible blob shapes inside an hour with no
version bump, the field is currently a label rather than a gate. Either check it (accept 2.0/2.1,
warn loudly otherwise) and add `#[serde(default)]` so absence is survivable, or drop it. A schema
that advertises a compatibility mechanism it does not implement is worse than one that admits it has
none.

### H2 Placeholder text buys a full stage, and `next_step()` invites exactly that

`filled()` trims, which closes the accidental case (`"   "` → still `Unrecorded`, and pinned by
`whitespace_and_owner_status_buy_nothing`). Measured, with the same stub in source, design_ref and
test_ref:

| value | resulting stage |
|---|---|
| `"TBD"` | **Tested** |
| `"-"` | **Tested** |
| `"n/a"` | **Tested** |
| `"todo"` | **Tested** |
| `"xxx"` | **Tested** |
| `" "` | Unrecorded (correct) |

This stopped being theoretical the moment the authoring UI landed: the next-step field pre-fills the
current value and tells the user "record a test-case reference for it", which is a direct
invitation to type `TBD` to make the number go up. The headline is deliberately a minimum, so one
stub row caps a diagram, and a bulk paste of `TBD` into the three reference columns of every row
reports the whole diagram as fully traced. Recommend a small denylist inside `filled()` (`tbd`, `todo`,
`n/a`, `na`, `none`, `-`, `.`, `?`) plus a minimum length. Cheap, and it protects the one thing the
design exists to produce: an honest number. The export/badge copy should also state that the stage is
about the record, never the world, since that is already the lib's own framing.

### H3 Duplicate reporting says "identifiers shared", readers hear "rows I can trust"

`trace_coverage()` counts identifiers that are shared, not rows involved. Measured: three messages all
numbered `1` report `duplicate_ids = 1` of `total = 3`; two messages numbered `""` and `"   "` report
`duplicate_ids = 1` (they trim to the same key), so the real defect, a requirement with no identity at
all, surfaces as a duplicate-identifier warning and `blocking_requirement` renders as an empty string.
For an RTM the number that blocks sign-off is how many rows you cannot trust.

Suggest: keep the metric, rename it `shared_identifiers`, add `surplus_rows = total -
unique_identifiers` (3 copies of `1` → 2), count `unnamed_requirements` separately, and fall back to
the list position when `blocking_requirement` would be empty. `next_sequence_number` guarantees
auto-allocation never collides and the renumber path now validates before writing, so remaining
duplicates arrive through hand-edited JSON or a future ingest, which is exactly the population this
report exists to surface.

### H4 No CSV/Markdown export: the matrix still cannot leave the tool

`TraceReport` now has everything an export needs, and none of it is rendered outside a live window:
`percent()` (`diagram.rs:382`) has zero callers, `TraceRow` is built only to be re-serialised into the
blob, and `distribution` is written but never read by a report. The practice's artifact is a
deliverable table joined against the fit-gap baseline; the fit-gap lane's output currently has no
route into `.rucd` and `.rucd` has no route out, so the two artifacts can only be reconciled by hand.
The blob (B1) was aimed at this need and is the wrong instrument for it: it is diff-hostile, it can
contradict the diagram if any future save path forgets to refresh it, and no reader uses it. An
export is generated on demand, diffable, and auditable. Also print `n/a` rather than `0` when
`total == 0`; "no requirements" and "no traceability" currently share a value in the file (the GUI's
`project_trace_line_for` already distinguishes them, so the gap is only in the artifact).

### H5 `parse_sequence` accepts non-canonical spellings that then defeat uniqueness

`main.rs:494` trims each component, so `"1. 2"` parses to `[1, 2]`, and `"01"` parses to `1`. Both
pass `parse_sequence`, and `sequence_is_free` compares raw trimmed strings
(`m.sequence_number.trim() == candidate`), so `"01"` and `"1"` are both "free" while naming the same
requirement. That reopens diagram-wide uniqueness through a spelling door, which is precisely what
`sequence_ids_stay_unique_across_the_diagram` is guarding. Fix is one line: after the all-digits check,
reject a component whose length exceeds 1 and which starts with `0`. Better still, compare canonical
forms (`format_sequence(&parse_sequence(a)?) == format_sequence(&parse_sequence(b)?)`) so uniqueness is
defined on the identity rather than its spelling. `format_sequence` currently exists and is dead
(`warning: function format_sequence is never used`) because it has exactly this job and no caller.
Same argument for storage: persist the canonical form so the file's id column is a stable join
key.

### H6 `elicited_id` is written but never read, so the citation problem is half solved

The alias is now recorded on the first renumber, which is the correct trigger. Nothing resolves
through it: no `find_by_citation(&self, id)`, the report rows carry only `spec_number`, the canvas
label shows the current number, and the log line just prints it. So the field's stated purpose, "what
lets a citation in an older document still resolve", is still unmet: a reader holding `FIN-AP-003`
cannot use this file to find which row that is, and a search for `3` in the file returns nothing if
the row was renumbered to `4`. Ship `find_by_citation` and let the export (H4) print `elicited_id`
when present and the dotted number otherwise. Small, and it is the last step of a feature that is
already 80% there.

### M1 `at_unix == 0` is an ambiguous sentinel

`TraceRevision::at_unix` uses 0 for "clock unavailable", which is also the epoch. `now_unix()` maps
pre-epoch clock errors to 0 and the reasoning is sound (an undated audit entry beats losing the
correction). Harmless while nothing sorts by it; a trap the moment an export shows "most recent
correction" or a date range. Prefer `Option<i64>` with `#[serde(default)]` so unknown does not look
like 1970.

### M2 Rejected renumber silently reverts the field with no visible error

The reject path is correct in data terms (no mutation, no history entry, a clear stdout line naming
both failure reasons). But it re-renders, which resets `msg_edit_sequence_id` to the old value, so the
user's typed id vanishes as they watch and the only explanation is a console line. Worth echoing the
reason into the pane itself: there is already a `trace_disclaimer` slot to reuse.

### M3 Sequence number is unique but not sortable

`sort_by_key` in `apply_message_order` orders the vector by target position and never touches ids,
and that is right. But nothing orders rows by `parse_sequence` lexicographic value, so a file can be a
valid RTM with rows in non-monotonic id order. For an artifact whose purpose is reading requirement
order top to bottom, an `ordered_by_identity()` helper (or a sort toggle) is worth it, and the
`*` correction marker already signals where order and identity disagree.

---

## 4. Design advice: the shape, judged against the practice

### What the design gets right

Keep these; they are load-bearing and they are the reason the rest of this review is affordable.

- **`sequence_number` as a dotted requirement identity that nothing rewrites automatically.** Bi-
  directional traceability needs a stable key; auto-renumbering on reorder would invalidate every
  external citation while looking like a fix. `apply_message_order` documents the choice and
  `reorder_preserves_dotted_identity` pins it.
- **Position and identity kept as separate columns** (`TraceRow::position` vs `spec_number`,
  `rows_keep_position_and_identity_as_separate_columns`). That separation is what the whole feature is
  for: a correction changes one without retiring the other.
- **The reorder audit trail.** The practice has no audit column. `TraceRevision` adds the one thing
  that distinguishes a corrected diagram from a mis-ordered one six months later, which is what the
  living-document pattern needs, and `duplicate_positions_are_recorded_as_separate_corrections` plus
  `a_no_op_move_records_nothing` show the semantics were thought through.
- **Headline = minimum across requirements**, now paired with a named blocker so a minimum is not a
  dead end. Averaging or maxing would let one well-documented row carry an entire diagram.
- **Stage describes the record, never the world**, and the tool "records the pointer, never the
  result". That is the discipline that keeps the practice's *Checkbox Exercise* anti-pattern from
  becoming a false claim; repeat it at the top of every export.
- **`record_reorder` takes `at_unix` as a parameter**, keeping the data model clock-free and the
  tests deterministic.
- **1-based positions in the file**, so what an auditor reads matches what the canvas prints.
- **The next-step + disclosure UI pattern**: meet the user at the one action that improves their
  data, keep the full form reachable. Better than a static six-field grid.

### Column-by-column verdict

| Practice column | `.rucd` home | Verdict |
|---|---|---|
| Req ID | `sequence_number` (internal dotted) + `elicited_id` (external) | **Both halves now exist and are writable.** Remaining: nothing resolves through the alias (H6), and the canonical-form gap lets two spellings name one row (H5) |
| Requirement | `rationale` + `service_name` | **Needs stating in the docs.** A service name is behaviour, not a requirement; `rationale` is the requirement text. Say so, or exports carry `process_request` where a sentence belongs |
| Priority (MoSCoW) | absent | **The one omission with consequences**, and now the right way to deviate: the doc comment names both omissions and their reasons. But the practice makes 100% coverage on Must-Have the go-live gate, and no tool can compute that gate from a `.rucd` file without priority. Either add optional free-text `priority` carried from the fit-gap baseline, or have the export join it from that baseline. Pick one; the two artifacts drift silently otherwise |
| Design Reference | `design_ref` | Match. Pointer only, and "the tool never opens it" is the correct boundary |
| Configuration Item | implicit `association_id` + `service_name` | **Do not add a field.** Export it as `assoc_id:service_name`; the line plus the call is this tool's configuration item and it is already in every row |
| Test Case ID | `test_ref` | Match |
| Test Result | absent | Correct to omit. The export should emit an empty Result column for the QA tool to fill, which keeps "no verdict from a diagram tool" intact |
| Defects | absent | Same: leave the column to the test tool |
| Sign-Off | `owner` + `status` | Now correctly disclaimed as user-asserted and stage-neutral, and excluded from stage arithmetic. Export should label it "record asserted", never "signed off"; a dated approval belongs in a tool that can hold one |
| Status | `status` | Match. Free text is right; document the recommended vocabulary (Complete / In Progress / Blocked / Deferred) without enforcing it |
| (not in template) audit trail | `revisions` | Keep; the addition the practice is missing |

### Gaps worth deciding explicitly

- **`TraceStage` is `#[serde(rename_all = "lowercase")]` with no catch-all.** A file written by a build
  with a wider enum will not load on this one, and vice versa, now in the *per-message* record too
  (`trace not object` and any future variant both fail hard). Only bites if the blob survives B1, but
  it is the same coupling class.
- **Display cap.** `MAX_NUMBER` now has a consumer, so a user can see `2/3` and know there is a ceiling
  and what clears it. Good; keep the `n of max` form in the export header too, so an artifact reader
  knows Tested is the end of the scale rather than a plateau.
- **Empty diagram is stage `unrecorded` in the file** (verified: an empty project writes
  `"stage": "unrecorded"`), which is indistinguishable from "requirements exist, none traced". Fine
  for a default; matters for any export or badge, which should print `n/a` (H4).
- **Two write paths for one column.** `msg_edit_source` is bound both by the disclosure field and by
  the next-step field (`next_field == 1` overwrites it). The comment at `main.rs:1647` says both paths
  must resolve to one value, and they do, but the last writer wins inside a single apply. Worth a
  test that edits the disclosure `source` while the next-step field also holds `source`, so the
  precedence is deliberate rather than incidental.

### Practice-derived process advice, still to apply

- **Seed from the Fit-Gap Matrix, do not invent ids in the editor.** Sample data already gestures at
  `Policy FIN-AP-003` / `TC-FIN-AP-003-01`. A real project's seed is that matrix's Must-Have and
  Should-Have rows: Req ID → `elicited_id`, requirement text → `rationale`, MoSCoW → priority (H4's
  join). Exclude Won't-Have; keep NFRs out of the diagram matrix, as the practice handles those
  through performance/security testing rather than per-row traces.
- **Update cadence.** `log_traceability` runs on reorder (`main.rs:779`); the stage and the duplicate
  warning are most useful at save, which is the moment the author is committing and still looking at
  the screen. One line in the save path.
- **Heat map must not be colour-only.** The Tritanopia theme landed, so a green/yellow/orange/red
  encoding of `TraceStage` is unreadable for part of the audience by construction. The `*` correction
  marker is the right model: number plus glyph, never colour alone.
- **100% on Must-Have is the gate.** Until priority exists in an artifact the export can read, the tool
  can report record completeness but cannot answer what the gate asks. State that limit at the top of
  every export.

---

## 5. Recommended landing sequence

| Step | Contents | Why in this position now |
|---|---|---|
| **P0** | Make the save atomic: write `<name>.rucd.tmp` in the same directory, then `fs::rename`; have `save_project` return the final path (`Result<PathBuf, String>`, as `TESTING.md` §3.2 asked and as `save_project_by_name` already does); add `#[serde(default)]` to `version` | Four lines, independent of the B1 decision, and it removes the mechanism that turns a crash into an unopenable file |
| **P1** | Decide **B1** before any `.rucd` with this shape leaves a dev machine (drop the blob, or full tolerance), and fold in **H1** (version gate or removal) and the name-coercion fixes in S2 | All three are schema/compat decisions that get strictly more expensive the moment a file is shared, and there is still no reader to update if the blob goes |
| **P2** | **H2** placeholder denylist, **H5** canonical-form compare + leading-zero rejection (gives `format_sequence` its caller), **H3** `shared_identifiers` / `surplus_rows` / `unnamed_requirements`, **M2** surface the reject reason in the pane | Small, self-contained, and all four protect the honesty of the number the UI now exists to move |
| **P3** | **H4** CSV/Markdown export + Coverage Summary, **H6** `find_by_citation`, fit-gap join for priority; **M1** `Option<i64>`, **M3** identity-ordered view | Export is what makes the matrix a deliverable; it wants H2/H3 settled so it does not publish inflated percentages |

---

## 6. Secondary notes

- **S1** `cargo clippy -p rs-dma-lib --all-targets` adds one
  `large size difference between variants` on `Action` (`history.rs:10`): `UpdateDuckType` carries two
  `ObjectInstantiation` values (≥ 440 bytes) against `ReorderMessages`'s heap-backed payload. Pre-
  existing for the update variants, but the tree was clean before this change, so it now fails the
  project's own clippy gate. Box the large payloads or add an allowed-with-reason attribute; cheaper
  now than after more variants arrive. Separately, `cargo check --workspace --all-targets` warns
  `function format_sequence is never used` (H5 has the caller it wants) and the workspace still carries
  the two pre-existing `workspace.package.version`/`edition` unused-field warnings.
- **S2** Save/name resolution, pre-existing, now load-bearing because the file is traceability
  evidence. Measured against the real `project_path_from_name`:

  | Typed name | Resolves to | Problem |
  |---|---|---|
  | `v1.2` | `v1.rucd` | a versioned spec name silently overwrites a different diagram |
  | `my.diagram` | `my.rucd` | `.diagram` lost |
  | `..` | `.../debug/..` | `fs::write` on a directory |
  | `../../etc/passwd` | escapes the exe dir | traversal |
  | `/tmp/evil` | `/tmp/evil.rucd` | absolute names leave the anchor |

  `set_extension` cannot represent a dotted stem, so append `".rucd"` when the name does not already end
  with it, reject `/`, `\` and any `..` component, treat everything else as opaque text. Open filters
  `["rucd", "json"]` (`main.rs:894`) while save-as filters `["rucd"]` (`main.rs:938`), so a `.json`
  diagram re-saves under a different name.
- **S3** Test coverage went from zero to real for the schema: `rs-dma-lib/tests/traceability.rs` adds
  15 tests, taking the lib to 66 and the workspace to 90, all passing. The list covers stage
  derivation, staging strictness, the minimum rule, `blocking_rows != total`, position/identity
  separation, reorder-undo-redo trail identity, duplicate counting, the elicited-id trigger, no-op
  moves, and `next_step`. That is the right list and it is what makes the undo/redo fix trustworthy
  rather than plausible. Two gaps remain: no test loads a partial, stale, or differently-shaped file
  (B1's whole failure class), and none round-trips a saved file through `load_project` to prove a
  renumber and its alias survive the file (H5/H6). The lib is where the schema lives, so that is where
  those guards belong.
- **S4** The two commented-out test sketches at the bottom of `tests/history_engine.rs` are gone, and
  the apply/invert extraction they were waiting on is reflected in the new tests. Nothing outstanding.

---

## 7. Tests to add

Existing coverage is good on stage semantics; these target the holes.

1. `load_survives_partial_derived_trace` — fixtures per row of B1's table: `{}`, `null`, blob minus
   `rows`, a row minus `stage`, partial `coverage`, 5-slot and 3-slot `distribution`, PascalCase
   `stage`, a deleted variant. Today all but the absent-key cases refuse to open. Skip if B1 removes
   the field, then keep test 2.
2. `load_survives_pre_rucd_and_future_files` — no `trace` key, no `derived_trace` key, no `version`
   key, and unknown extra keys at every level. `load_tolerates_unknown_future_fields` covers the top
   two only; the `version` case fails today (H1).
3. `save_is_atomic_and_replaces_in_one_step` — name `v1.2` must write `v1.2.rucd` not `v1.rucd`, and
   a simulated mid-write failure leaves the previous file intact rather than truncated (P0/S2).
4. `renumber_survives_save_load_roundtrip` — set an id through the renumber path, save, load, and
   assert both the new `sequence_number` and the preserved `elicited_id`, plus a byte-stable second
   round-trip. Today the write side is tested in memory only.
5. `find_by_citation_resolves_the_elicited_id` — a row renumbered `3` → `4` is reachable as both `3`
   and `4` (H6), once the lookup exists.
6. `duplicate_spellings_do_not_defeat_sequence_uniqueness` — with `1` in use, `"01"` and `"1. 2"` are
   the same identity and must not both be accepted (H5).
7. `placeholder_text_does_not_raise_the_stage` — `"TBD"`, `"-"`, `"n/a"`, `"todo"` for each of
   source/design_ref/test_ref. All reach `Tested` today (H2).
8. `duplicate_metrics_separate_shared_ids_from_unnamed_rows` — three messages numbered `1` → 1 shared
   identifier, 2 surplus rows; `""` and `"   "` → 2 unnamed, 0 shared, and a non-empty blocker label
   (H3).
9. `coverage_percent_and_distribution_render` — one assertion that an export's percentages agree with
   `TraceCoverage`, so the numbers an auditor reads are the same ones `trace_report()` computed (H4).
10. `empty_diagram_export_says_na` — `total == 0` must not print stage 0 (H4).
11. `next_step_field_and_disclosure_agree_on_one_column` — set both the next-step value and the
    disclosure field for `source` in one apply, and assert which one wins (H4's precedence note).

---

## 8. Bottom line

The conceptual core is sound and in places better than the template it follows: an immutable dotted
identity plus a recorded correction is the right way to make order fixes safe, the minimum-based
headline paired with a named blocker is the right diagnostic, the exclusions (test results,
self-declared acceptance, CMMI vocabulary) are argued rather than forgotten, and the schema now has
15 tests plus a working authoring path behind it.

Two things remain between this and a finished feature. The structural one is **B1**: the only
persisted field that nothing reads is the only part of the schema that can make a file unopenable, it
is 47-53% of the file's own content, it turns a two-row reorder into a 10-line diff, and three
incompatible shapes of it were written during the hour this review ran with no version gate to catch
any of them. Dropping it costs no functionality, and an export serves the stated audience better.

The other is honest measurement: **H2** lets stub text reach `Tested` on a diagram whose headline is
deliberately a minimum, **H3** under-reports broken identities, **H5** lets one requirement hold two
spellings, and **H6** leaves the alias unresolvable. Each is small, and together they decide whether
the number the new UI now works to raise can be believed. The matrix also still cannot leave the tool
(H4), which is the difference between an RTM and a status display.

P0 is four lines. P1 is one decision, best made before a file with this shape is shared.
