# Expert review — Slint message-editor pane

File: `rs-dma-uml-collab-diagram/src/mainwindow.slint`
Snapshot pinned at: `md5 e60ed6297a3889d55cc5496eca3831a7` (`~/jcode-scratch/pinned.slint`, identical to live)
Rust side read at `src/main.rs` md5 `dd2903f9336a97650591eb46224c33f6`
Toolchain: `~/slint/target/release/slint-viewer`

Line numbers for `src/main.rs` are from the version above. That file is being edited concurrently
with this review (a save-path change landed mid-review and shifted later lines by ~32), so re-check
them before applying a patch. All Slint line numbers are stable against the pinned md5 above.

Status: `slint-viewer --check src/mainwindow.slint` passes. No `MouseArea` remains. The old
compile blocker is resolved. Everything below is a runtime/layout defect found by rendering the
real file with synthetic data and by isolated probes (`probe_p5..p23.slint`).

Geometry used throughout (measured from real renders, `1200x750`):

| Box | x range | width |
|---|---|---|
| Properties pane (line 1407) | 880 .. 1200 | 320 |
| Outer editor `VerticalLayout` (1442) | 895 .. 1185 | 290 |
| `msg_form` content box (1463) | 905 .. 1175 | **270** |
| Card interior (after 1px border) | 896 .. 1183 | 287 |

Vertical: `canvas_y = titlebar 34 + toolbar 50 = 84`. Pane height = `750 - 84 = 666`.
Card top at y=275. Collapsed card height 340 (fits, ends 614). Expanded card height 629 (ends 903).

---

# 1. Real bugs

## P1 — Expanded pane overflows the window; Apply and the lower half are unreachable

Severity: high. Reproduced at the app's own preferred size.

Evidence:

- `1200x750`, expanded (`pin_e.png`): card paints rows 275..749 and is cut by the window edge.
  The Apply button (`#1640b0`) is **absent from the render entirely**.
- `1200x620`, expanded (`pin_short.png`): same, no Apply.
- `1200x1400`, expanded (`pin_tall.png`): card 275..903, Apply present at rows 864..893.
- `1200x750`, collapsed (`pin_c.png`): card 275..614, Apply present at rows 575..604. This is the
  only state that currently fits.
- `640x400` (`pin_min.png`): chip and Move controls cut off even collapsed.

Two independent causes:

1. `src/mainwindow.slint:1445`
   ```slint
   height: root.height - canvas_y - 205px;
   ```
   gives the layout 461px at 750px height, but the expanded card needs 629px. `alignment: start`
   plus no clipping means the surplus is painted outside, not scrolled.
2. No `clip: true` on the pane (1407) or the card (1455), and nothing is scrollable. Confirmed by
   probe `p8.slint`: a sized `Rectangle` does not clip its layout children unless `clip` is set.

Also: `src/mainwindow.slint:1123-1124` sets only `preferred-width`/`preferred-height`. There is no
`minimum-width`/`minimum-height`, so the window can be resized below what the pane needs.

### Fix — put the editor in a builtin `Flickable`

Probe results that constrain the design:

- Probe `p13.slint`: a `Flickable` clips its content at the viewport edge on its own; `clip` on an ancestor is
  not required for the scroll region.
- Probe `p22.slint` (variant A): with content offset at `y: 10px`, the *automatic* `content-height` measured 175
  while the true content bounding box was 185 → the last 10px is unreachable. Do not rely on the
  automatic value when the inner layout is offset.
- Probe `p23.slint` (V1): with the inner layout at `x: 0; y: 0`, `width: parent.width`, `padding: 10px`, and
  `content-height: inner.preferred-height`, content-height = 195 for a 195px content box, and
  `content-height - height` = 75 for a 120px viewport. Correct, and no binding loop.
- Earlier attempt `content-height: content.height` where content is viewport-sized caused a binding
  loop. Keep `preferred-height`.

Concrete replacement. At 1407, add clipping:

```slint
// line 1407
Rectangle {
    x: root.width - properties_width; y: canvas_y; width: properties_width; height: root.height - canvas_y;
    background: Theme.bg_dim; border-width: 1px; border-color: Theme.border;
    clip: true;                                     // ADD
```

Replace the wrapper at 1442..1449 (the block currently starting `VerticalLayout { x: 15px; y: 190px; ... height: root.height - canvas_y - 205px; ... }`) with:

```slint
        // Scrollable editor viewport. `Flickable` here is the builtin element; it is
        // NOT exported by std-widgets.slint in this build, so it must not be imported.
        prop_scroll := Flickable {
            x: 15px;
            y: 190px;
            width: properties_width - 30px;
            height: root.height - canvas_y - 205px;
            interactive: true;
            // Decoupled from the viewport: binding content-height to inner.height loops.
            content-height: prop_form.preferred-height;

            prop_form := VerticalLayout {
                x: 0px;
                y: 0px;
                width: parent.width;
                // No height: the layout is content-sized, the Flickable is the viewport.
                spacing: 6px;
                alignment: start;

                // ... existing message card moves here unchanged ...
            }
        }
```

If you also want the header block (1416..1435) to scroll, move it inside `prop_form` instead of
duplicating a second Flickable.

The card itself then becomes (see P6 for the sizing rationale):

```slint
            if (selected_msg_id != "") : Rectangle {
                height: msg_form.preferred-height;
                background: Theme.bg_main;
                border-width: 1px;
                border-color: Theme.border;
                border-radius: 4px;

                msg_form := VerticalLayout {
                    x: 0px; y: 0px;
                    width: parent.width;
                    padding: 10px;
                    spacing: 5px;
                    alignment: start;
                    ...
                }
            }
```

Note: with a Flickable, wheel/drag scroll works, but there is no visible scrollbar (builtin
`Flickable` draws no indicator, and `ScrollBar` is not exported from `std-widgets.slint` in this
build — verified error). So the overflow is invisible unless you add your own affordance. Here is a
working custom indicator, compile-checked and rendered at three scroll offsets in `p29.slint`:

```slint
// Normalised scroll position, clamped so the thumb cannot overshoot the track.
// content-height > height guards the divide-by-zero when nothing overflows.
property <float> prop-track:
    prop_scroll.content-height > prop_scroll.height
      ? Math.max(0.0, Math.min(1.0,
            prop_scroll.content-y / (prop_scroll.content-height - prop_scroll.height)))
      : 0.0;

if prop_form.preferred-height > prop_scroll.height : Rectangle {
    x: prop_scroll.x + prop_scroll.width - 4px;
    y: prop_scroll.y;
    width: 3px;
    height: prop_scroll.height;
    background: Theme.border;
    border-radius: 1px;

    Rectangle {
        width: parent.width;
        height: Math.max(20px, parent.height * (prop_scroll.height / prop_scroll.content-height));
        y: (parent.height - self.height) * prop-track;
        background: Theme.fg_dim;
        border-radius: 1px;
    }
}
```

Three gotchas found while validating this, worth knowing before you write your own:

- `viewport-height` is **deprecated** here: "Please use 'content-height' instead". Use
  `prop_scroll.height` for the viewport size.
- Inside a nested element a bare `height` does not resolve to the element's own height — verified
  error "Unknown unqualified identifier 'height'. Did you mean 'self.height'?". Use `self.height`.
- `length / length` is a float, but `length * float` needs the float to come first or be explicit;
  keeping `prop-track` as `property <float>` avoids the "Cannot convert float to length" error.

Measured behaviour (200px card, 170px viewport, 258px content): thumb rows move 25 → 54 → 83 for
`content-y` 0 → 44 → 100, constant 112px height, always fully inside the 25..194 track.

If you would rather not carry that, the minimal honest affordance is a static hint that only
appears while there is more below:

```slint
if prop_form.preferred-height > prop_scroll.height + prop_scroll.content-y : Text {
    text: "\u{2193} more";
    color: Theme.fg_dim;
    font-family: "Atkinson Hyperlegible Mono";
    font-size: 11px;
}
```

Also add minimum sizes so the collapsed state cannot be cut off. `Window` supports it, but the
spelling matters: `minimum-width`/`minimum-height` are deprecated in this build (verified warning
"Please use 'min-width' instead"), so use:

```slint
    // lines 1123-1124
    preferred-width: 1200px;
    preferred-height: 750px;
    min-width: 900px;          // ADD
    min-height: 560px;         // ADD
```

This does not contradict the comment at 1120-1122. That comment warns against binding plain
`width`/`height` *together with* `min-*`; the file only sets `preferred-*`, so `min-*` is safe.
Verified: a `Window` with `preferred-*` plus `min-width`/`min-height` compiles with no warning.
Caveat: the headless viewer's `--size` flag overrides the minimum, so `pin_min.png` (640x400)
cannot be used to confirm enforcement — it only confirms the cut-off. Enforce once under a real
window manager.

### Alternative if you do not want a Flickable

Cap the disclosure so the collapsed pane is the only tall state:

```slint
Rectangle {
    height: root.height - canvas_y - 215px;
    clip: true;
    msg_form := VerticalLayout { ... }
}
```

This is worse: the fields still exist but cannot be reached. Use the Flickable.

---

## P2 — Fixed-width chip and Move-button rows overflow the form box horizontally

Severity: high. Guaranteed overflow at the default pane width.

Arithmetic: `msg_form` width = `properties_width - 30 - 20 = 270px`.

- `src/mainwindow.slint:1639` `width: 136px; height: 28px;` and `:1659` `width: 138px; height: 28px;`
  in a row with `spacing: 4px` (1637) → 136 + 4 + 138 = **278 > 270**.
- `src/mainwindow.slint:1762` and `:1767` `width: 136px` on two `WizardButton`s, row `spacing: 4px`
  (1760) → **276 > 270**.

Measured from `pin_tall.png` (expanded):

| Element | measured x | expected right limit |
|---|---|---|
| Forward chip | 906 .. 1039 | — |
| Reversed chip | 1046 .. **1181** | 1175 |
| Move Up | 906 .. 1039 | — |
| Move Down | 1046 .. **1179** | 1175 |

The right edge crosses the `msg_form` box and touches the card border at 1183. Because
`properties_width` is `in-out` (1186) and the pane is resizable by design intent, any narrower
pane widens the overflow. Probe `p16.slint` confirms the failure mode: a `width: 136px` Rectangle inside a
100px layout cell is painted at full 136px, i.e. Slint honours the hard binding and overflows
rather than shrinking.

### Fix A — direction chips: let the row divide the width

These are already plain `Rectangle`s, so stretch works directly. Probes probes `p14.slint` and `p20.slint`-C confirm two
`horizontal-stretch: 1; min-width: 0px` Rectangles in a 160px cell divide it exactly (77/78 and
78/78). Replace 1636..1678:

```slint
                    HorizontalLayout {
                        spacing: 4px;

                        Rectangle {
                            horizontal-stretch: 1;
                            min-width: 0px;
                            height: 28px;
                            background: msg_edit_reversed ? Theme.bg_button : Theme.bg_selected;
                            border-width: 1px;
                            border-color: msg_edit_reversed ? Theme.border : Theme.border_object_selected;
                            border-radius: 4px;
                            Text {
                                x: 0px; y: 0px;
                                width: parent.width;
                                height: parent.height;
                                text: "\u{27f5} Forward";
                                font-family: "Atkinson Hyperlegible Mono";
                                font-size: 12px;
                                font-weight: 400;
                                overflow: elide;
                                horizontal-alignment: center;
                                vertical-alignment: center;
                                color: msg_edit_reversed ? Theme.fg_secondary : Theme.fg_main;
                            }
                            TouchArea {
                                mouse-cursor: MouseCursor.pointer;
                                clicked => { msg_edit_reversed = false; }
                            }
                        }

                        Rectangle {
                            horizontal-stretch: 1;
                            min-width: 0px;
                            height: 28px;
                            background: msg_edit_reversed ? Theme.bg_selected : Theme.bg_button;
                            border-width: 1px;
                            border-color: msg_edit_reversed ? Theme.border_object_selected : Theme.border;
                            border-radius: 4px;
                            Text {
                                x: 0px; y: 0px;
                                width: parent.width;
                                height: parent.height;
                                text: "Reversed \u{27f6}";
                                font-family: "Atkinson Hyperlegible Mono";
                                font-size: 12px;
                                font-weight: 400;
                                overflow: elide;
                                horizontal-alignment: center;
                                vertical-alignment: center;
                                color: msg_edit_reversed ? Theme.fg_main : Theme.fg_secondary;
                            }
                            TouchArea {
                                mouse-cursor: MouseCursor.pointer;
                                clicked => { msg_edit_reversed = true; }
                            }
                        }
                    }
```

`TouchArea` needs no explicit size here: Probe `p17.slint` measured an unsized `TouchArea` inside a
160x80 `Rectangle` as exactly 160x80, so it already covers the chip. (The current code is correct
on that point.)

### Fix B — Move Up / Move Down: override width at the instance site

Measured and important: `horizontal-stretch: 1; min-width: 0px` on a **component instance** does
**not** shrink it when the component sets its own `width` internally. Probe `p17.slint`: two `Btn`s with
`width: txt.preferred_width + 28px` in a 160px cell came out 93 + 93 = 186 → overflow. `p20.slint`-A:
`alignment: stretch` on the row in `p20.slint` gave the same overflow (green bar to x=199 in a
10..170 cell).

Probes `p19.slint`-A and `p20.slint`-B: replacing the binding at the instance site works exactly — 78 + 78 = 156 + 4 =
160, a perfect fit. `WizardButton` is a `Rectangle` (176..), whose own width comes from line 181
`width: txt.preferred_width + 28px`, so an instance-site `width:` overrides it.

Replace 1758..1770:

```slint
                    HorizontalLayout {
                        spacing: 4px;
                        WizardButton {
                            width: (msg_form.width - 4px) / 2;
                            min-width: 0px;
                            label: "\u{25b2} Move Up";
                            clicked => { move_message_up(msg_edit_displacement); }
                        }
                        WizardButton {
                            width: (msg_form.width - 4px) / 2;
                            min-width: 0px;
                            label: "\u{25bc} Move Down";
                            clicked => { move_message_down(msg_edit_displacement); }
                        }
                    }
```

Referencing the named outer layout from inside a nested layout is safe; `p19.slint` compiled with no
binding loop. `Apply` (1776) stays content-width and left-aligned, which is correct.

If you prefer the component to own this, `WizardButton` cannot use `parent` in its own root
binding — verified error:

```text
error: Cannot access id 'parent'
```

so instead add an input:

```slint
component WizardButton inherits Rectangle {
    in property <string> label: "";
    in property <bool> primary: false;
    in property <bool> fill: false;                       // ADD
    callback clicked;

    width: fill ? txt.preferred_width + 28px : txt.preferred_width + 28px; // keep default
    horizontal-stretch: fill ? 1 : 0;                     // ADD
    min-width: 0px;                                       // ADD
    ...
}
```

but note the `p17.slint` / `p20.slint`-A evidence: stretch alone will not beat a hard instance-site `width`, so pick one
mechanism. Fix B is the verified working one.

---

## P3 — The sticky trace disclaimer never clears

Severity: medium-high, wrong information on screen.

`trace_disclaimer` is written from Rust in exactly two places, both rejection paths:

- `src/main.rs:1927` `"Rejected id: use dot-separated positive numbers, no leading zero (1, 2.1, 3.2.4)"`
- `src/main.rs:1937` `"Rejected id {canonical}: already used by another message"`

`grep -n "set_trace_disclaimer" src/main.rs` returns only those two. `render_all` (2674) never
resets it, and 2851-2858 clears the other trace fields but not this one. The Slint default is set
once at `src/mainwindow.slint:1263`.

Result: after one rejected id, the banner at `src/mainwindow.slint:1435` keeps reading
"Rejected id ..." for every subsequently selected message, because its condition is only
`selected_msg_id != ""`.

Fix in `render_all`, alongside the existing clears (`src/main.rs:2851-2858`):

```rust
    window.set_msg_trace_next_label("".into());
    window.set_msg_edit_next_value("".into());
    // The rejection banner is transient. Anything that re-renders a message
    // selection overwrote or invalidates it, so restore the standing text here
    // and let the rejection paths below set it *after* render_all.
    window.set_trace_disclaimer("Derived stage, not an appraisal".into());
```

and move the two `set_trace_disclaimer` calls so they run after `render_all`, which the code at
1925-1927 already does for the first one; keep that ordering.

Related display bug on the same line: `1435` uses `overflow: elide` in a `properties_width - 30`
box (290px). Probe measurement: an 11px elided string stops at x=256 of a 260px box. The rejection
message is 95 characters ≈ 620px at 11px mono, so it is cut to roughly 40 characters: "Rejected id:
use dot-separated positive n…". Recommend `wrap: word-wrap` plus an `if` so it only takes space when
non-empty, and keep it inside the scrolling layout from P1 rather than at `y: 165px`.

---

## P4 — `apply_message_edit` + `render_all` can clobber the field being typed in

Severity: medium-high; affects typing, caret, and undo.

The pattern, e.g. `src/mainwindow.slint:1496-1498`:

```slint
text <=> msg_edit_sequence_id;
accepted => { apply_message_edit(); }
```

`accepted` runs Rust (`src/main.rs:1868`), which trims/normalises (1873-1876,
`canonical_sequence` at 1919) and then calls `render_all(..., Selection::Message(&id))`.
`render_all` writes the same properties, and it does so in two passes:

- `src/main.rs:2853` `window.set_msg_edit_sequence_id("".into());` — unconditional clear, runs for
  every selection kind
- `src/main.rs:2925` `window.set_msg_edit_sequence_id(msg.sequence_number.clone().into());`

So even when the typed value is already canonical, the property is driven `typed -> "" -> typed`.
Two-way bound `TextInput.text` follows those writes, and Slint treats an externally changed text as
a new value: the cursor and anchor are clamped and the undo stack is reset. Pressing Enter inside
the id field can therefore jump the caret to the end and destroy undo. If the id was rejected, the
clear at 2853 also erases the text the user needs in order to fix it. The code already knows this:
the comment at `src/main.rs:1923-1925` reads "Render first, then write the reason: re-rendering
clears the slot, and the typed id is about to vanish from the field". That is a workaround for the
bug rather than a fix: the reason string survives, the typed value does not, so the user cannot see
what they mistyped.

Recommended, strongest first:

1. Stop clearing fields that are two-way bound to an editor that is about to be refilled. In
   `render_all`, guard the clears so the Message branch owns them:

```rust
    // Only clear edit-buffer fields when no message is selected; otherwise the
    // Message branch below writes the authoritative value and a transient ""
    // would land inside the TextInput the user is typing in.
    let editing_message = matches!(selection, Selection::Message(_));
    if !editing_message {
        window.set_msg_edit_sequence_id("".into());
    }
```

2. Guard the writes with equality so a no-op commit cannot disturb the widget:

```rust
                let want_id: SharedString = msg.sequence_number.clone().into();
                if window.get_msg_edit_sequence_id() != want_id {
                    window.set_msg_edit_sequence_id(want_id);
                }
```

3. Architecturally, split draft from model. Keep `msg_edit_*` as UI-owned drafts that Rust only
   seeds on selection change (`selected_msg_id` differs), and never re-push during a commit of the
   same message:

```rust
    let previous = sel_msg_edit.borrow().clone();
    // ...mutate project...
    render_all(&msg_edit_win, &proj, Selection::Message(&id));
    // Restore the caret-owned draft only if a *different* message is now selected.
    if previous.as_deref() != Some(id.as_str()) {
        // render_all already seeded it
    } else {
        msg_edit_win.set_msg_edit_sequence_id(want_id_before_render);
    }
```

4. Verify normalisation is idempotent (`canonical_sequence(canonical_sequence(x)) == canonical_sequence(x)`) so
   the round trip settles in one step.

Also: `apply_message_edit` is on every `accepted` handler of six fields (1616..1631, 1498, 1523,
1585). Enter in any of them triggers a full re-render. If only the trace fields changed, a targeted
refresh is cheaper and safer.

---

## P5 — `trace_show_all` and `msg_edit_displacement` are never reset on selection change

Severity: medium.

`src/mainwindow.slint:1251` `in-out property <bool> trace_show_all: false;`
`src/mainwindow.slint:1269` `in-out property <int> msg_edit_displacement: 1;`

Verified Rust write counts:

```text
set_trace_show_all           0
set_msg_edit_displacement    0
set_properties_width         0
```

Consequences:

- Expand "other trace fields" on one message; select another message, or select an object, and the
  pane stays expanded with the previous message's content, changing the card height and the scroll
  extent unexpectedly.
- `msg_edit_displacement` is a pending "move by N" that survives a message change. Bumping it to 7
  then selecting a different message silently applies 7 to the new target. The clamp at 1736/1752
  only bounds the value, not its lifetime.

If that persistence is not intended, reset in `render_all` (and note `set_properties_width` does
not exist, so the pane is currently fixed at 320 despite being declared `in-out`):

```rust
    // Per-selection UI state. Both are transient intents, not document state,
    // so carrying them to a newly selected message would be misleading.
    if selection_changed {
        window.set_trace_show_all(false);
        window.set_msg_edit_displacement(1);
    }
```

Track it with the existing `sel_msg_edit` borrow: compare the previous id with the new id before
overwriting. If persistence *is* intended, name it in the Slint comment block at 1249-1251 so the
next reader does not file this as a bug.

---

# 2. Fragility and maintainability

## P6 — Manual `preferred-height + 20px` with hand-placed `x/y` inside the box

`src/mainwindow.slint:1457`, `:1464-1465`:

```slint
height: msg_form.preferred-height + 20px;
...
msg_form := VerticalLayout {
    x: 10px; y: 10px;
    width: parent.width - 20px;
```

The `20px` is the literal sum of the two `10px` placements, duplicated in two places and silently
coupled to the border width. Probe `p9.slint` verified the idiomatic form works in all four states
(history row absent/present x disclosure off/on):

```slint
            if (selected_msg_id != "") : Rectangle {
                height: msg_form.preferred-height;
                background: Theme.bg_main;
                border-width: 1px;
                border-color: Theme.border;
                border-radius: 4px;

                msg_form := VerticalLayout {
                    x: 0px; y: 0px;
                    width: parent.width;
                    height: parent.height;
                    padding: 10px;
                    spacing: 5px;
                    alignment: start;
```

`height: parent.height` on a layout inside a rectangle whose height comes from that layout's own
`preferred-height` is not a loop: `preferred-height` does not depend on the assigned `height`. P9
confirmed correct growth and shrink. Adding a field later changes nothing else.

## P7 — `if` vs `visible:` — current file is correct, and the rule is confirmed with numbers

The pane already uses `if` throughout, and this is the right call:

- `:1532` `if project_trace_line != "" : Text {`
- `:1544` `if msg_trace_line != "" : Text {`
- `:1555` `if msg_trace_history != "" : Text {`
- `:1566` `if msg_trace_next_field > 0 : HorizontalLayout {`
- `:1611` `if trace_show_all : VerticalLayout {`
- `:1455` `if (selected_msg_id != "") : Rectangle {`

Audit result: `awk 'NR>=1440 && NR<=1800 && /visible:/ ...'` on the pinned file returns **nothing**.
There are no `visible:` rows left inside the message pane, so nothing to convert. Keep it that way.

**`visible: false` does reserve layout space.** Measured directly in `p32.slint`, two identical
three-item `VerticalLayout`s (each item `height: 30px`, `spacing: 0px`), one hiding the middle item
with `if`, one with `visible:`:

| Variant | `preferred-height` | rendered bands |
|---|---|---|
| `if cond:` (cond false) | **60px** | red 10..40, blue 40..70 |
| `visible: cond` (cond false) | **90px** | red 10..40, empty 40..70, blue 70..100 |

The invisible element still reports `mid.y = 30px`, `mid.height = 30px`, and the layout still counts
it in `preferred-height`. It paints nothing and occupies everything. So for any row that must
collapse, `if` is required, not cosmetic:

```slint
// WRONG: leaves a 30px hole and inflates the card's preferred-height
Rectangle { height: 30px; visible: some_condition; }

// RIGHT: leaves the layout tree, so the card shrinks
if some_condition : Rectangle { height: 30px; }
```

This matters twice here. First, `msg_form.preferred-height` is what sizes the card (1457), so a
`visible:` row would add dead height to the card and worsen the P1 overflow. Second, an invisible
but space-occupying row is a click target that renders as blank space. The comment at 1442-1443
already records this as the "T17 lesson"; the numbers above are the confirmation.

Correction to an earlier pass of this review: I briefly reported the opposite conclusion from a
misread of the `vis4.slint` band output. The band data in that probe in fact shows the same thing as
`p32.slint` (hidden stack spans 20..110, `if` stack spans 20..80). Treat this section as the
settled answer.

## P8 — `parent.` reference audit, by line

All currently valid; the risk is future edits.

| Line | Expression | Direct parent | Verdict |
|---|---|---|---|
| 1465 | `parent.width - 20px` | card `Rectangle` | valid, becomes redundant under P6 |
| 1495, 1520, 1582 | `parent.width - 16px; height: 20px` | field `Rectangle` (h 30/26) | valid |
| 1607 | `width: parent.width; height: parent.height` | disclosure `Rectangle` (1594) | **redundant**; `--check` reports both as default-valued. Unsized `TouchArea` already equals the parent (probe `p17.slint`). Delete the line's bindings, keep the element |
| 1616..1631 | `x: 8px; y: 3px; width: parent.width - 16px; height: 20px` | field `Rectangle` | valid |
| 1646-1647, 1666-1667 | `width/height: parent.width/height` | chip `Rectangle` | needed for centring |
| 1714, 1725, 1735, 1741, 1751 | `height: parent.height`, fixed `width` | stepper `Rectangle` (h 28) | valid; x offsets 2/24/60 are hand-tuned to the 82px box |

Hard rule to record, verified by compiler error:

```text
error: Element 'VerticalLayout' does not have a property 'parent'
```

so `msg_form.parent.height` is invalid. If a layout needs its container's size, name the
container:

```slint
card := Rectangle {
    ...
    msg_form := VerticalLayout { width: card.width; height: card.height; }
}
```

## P9 — No explicit edition

`--check` reports:

```text
info: No edition is set, so the language behavior changes up to 1.19 don't apply
```

Verified: this is not currently breaking the pane. Probe `p6.slint` showed `preferred-height` includes
children created by `if` under the default edition, `--edition 1.19`, and `--edition 1.20`, and the
real pinned file renders byte-identical collapsed/expanded screenshots under default and 1.19.
Pin it anyway so future layout-semantics changes cannot silently alter the pane:

```rust
// build.rs
fn main() {
    let mut config = slint_build::CompilerConfiguration::new();
    config = config.with_edition((1, 19));
    slint_build::compile_with_config("src/mainwindow.slint", config)
        .expect("Error compiling .slint file");
}
```

Confirmed present in `slint-build` 1.19.1: `pub fn with_edition(mut self, edition: (u32, u32))`
and `pub fn compile_with_config(path, config)`.

## P10 — Do not import style widgets

Verified errors in this build:

```text
error: No exported type called 'Flickable' found in "std-widgets.slint"
error: No exported type called 'ScrollBar' found in "std-widgets.slint"
```

Use the builtin `Flickable` element directly (probes `p11.slint` and `p13.slint` work with no
import). Keep avoiding
fluent/material/cosmic/Qt components; the pane's explicit `Theme.*` colours are what make contrast
independent of the OS scheme, which the comment at 1443-1445 is about.

## P11 — `properties_width` is `in-out` but nothing can change it

`src/mainwindow.slint:1186` declares `in-out property <length> properties_width: 320px;` and the
divider is drawn at 1404 with no drag handler; `grep set_properties_width src/main.rs` is empty. So
the pane is effectively fixed at 320px, which is what makes P2's arithmetic an always-overflow
rather than a sometimes-overflow. Either wire the divider or drop it to `property`. The `136/138px`
hard widths in P2 will not survive the day it becomes draggable.

## P11b — The outer editor layout duplicates the `205px` magic number against `190px`

`src/mainwindow.slint:1444-1445`:

```slint
width: properties_width - 30px;
height: root.height - canvas_y - 205px;
```

The layout starts at `y: 190px` inside a pane of height `root.height - canvas_y`, so the bottom
margin is `205 - 190 = 15px` while the top offset and the side insets are `15px`/`30px`. Two
unrelated literals encode one intended 15px margin, so changing the header height silently changes
the bottom gap. Under P1 the height binding stays but the constant should be expressed as the
margin it is:

```slint
x: 15px;
y: 190px;
width: properties_width - 30px;
height: parent.height - self.y - 15px;   // parent is the pane Rectangle at 1407
```

or name the pane (`pane := Rectangle {` at 1407) and use `pane.height - 205px` so the pair
`190px`/`205px` is visibly one offset plus one margin. Both forms verified in `p30.slint`: they
compile clean and give the same height (75px) in a 280px pane. Note the `self.` prefix is required
— a bare `y` fails with "Unknown unqualified identifier 'y'. Did you mean 'self.y'?". Either way, do
not add a third place that assumes 205.

---

# 3. Polish

## P12 — Selected chip label contrast fails for 12px text

Measured WCAG ratios (`src/mainwindow.slint:43` `fg_on_accent: #000000`, `:69` `bg_selected: #2266ae`):

| Foreground on `#2266ae` | ratio | verdict |
|---|---|---|
| `fg_on_accent` `#000000` (line 1652, active Forward chip today) | 3.58:1 | AA-large only, fails at 12px |
| `fg_on_accent` `#000000` (line 1672, active Reversed chip today) | 3.58:1 | AA-large only |
| `fg_secondary` `#a0d7f2` (the same token in its other branch) | 3.77:1 | AA-large only |
| `fg_main` `#ffffff` | **5.87:1** | AA |

Fix is in the P2 replacement: use `Theme.fg_main` for the active chip label at both 1652 and 1672
instead of `Theme.fg_on_accent`. The inactive branch (`fg_secondary` on `bg_button` `#303030`) is
already 8.48:1 AAA, so only the selected side changes.

Trap worth removing or documenting: `fg_on_accent` (`#000000`) on `bg_button_primary` (`#1640b0`, line 67) is **2.39:1**, which fails
outright. This is latent rather than live: `WizardButton` picks its label colour at line 199 as
`primary ? Theme.fg_main : Theme.fg_secondary`, so `Apply` (`primary: true`, 1777) correctly gets
white. The trap is the token name: `fg_on_accent` reads like "text to put on an accent fill" and
line 1939 already uses it as a text colour. Any future `primary: true` surface coloured with
`fg_on_accent` will be unreadable. Rename it to say what it actually pairs with, or set it to
`#ffffff`.

Everything else in the pane already passes:

| Text | ratio | verdict |
|---|---|---|
| `fg_dim` `#989898` on card `#000000` (1537, 1549, 1560) | 7.28:1 | AAA |
| `fg_secondary` `#a0d7f2` on card `#000000` (1575, 1631) | 13.50:1 | AAA |
| `fg_cyan` `#00d3d0` on card `#000000` (borders, 1723/1749) | 11.23:1 | AAA |
| `fg_secondary` on `bg_button` `#303030` (inactive chip, 1652/1672) | 8.48:1 | AAA |
| `fg_main` on `bg_button_primary` (Apply, 1776) | 8.77:1 | AAA |

## P13 — 18px disclosure row is a small hit target

`src/mainwindow.slint:1595` `height: 18px;` with an 11px label. Full-width and clickable (verified
parent-sized `TouchArea`), but 18px is thin next to the 28px chips. `height: 24px` costs 6px.

## P14 — No pointer cursor on any click target

`grep -c "mouse-cursor" src/mainwindow.slint` is **0**. The chips (1656, 1676), the disclosure row
(1606), the stepper (1734, 1749) and every `WizardButton` give no hover affordance, which for a
custom-drawn UI makes click targets guesswork. Add to each:

```slint
TouchArea {
    mouse-cursor: MouseCursor.pointer;
    clicked => { ... }
}
```

Included in the P2 replacement.

## P15 — Invalid font placement, and font inheritance is not available on `Rectangle`

Verified errors:

```text
error: Unknown property font-family in Rectangle
error: Unknown property font-size in Rectangle
```

So the current per-`Text`/per-`TextInput` repetition of
`font-family: "Atkinson Hyperlegible Mono"` is the only option short of a wrapper component. It is
not a bug. If the repetition is the concern, factor it once:

```slint
component FieldLabel inherits Text {
    font-family: "Atkinson Hyperlegible Mono";
    font-size: 11px;
    font-weight: 400;
    color: Theme.fg_dim;
}
```

Note also `Window` rejects `font-family` (same error class), so there is no root-level default.

## P16 — Redundant default bindings from `--check`

Non-bugs, safe to remove; one is already listed above:

- 1607 `width: parent.width; height: parent.height` on a `TouchArea` (both default)
- default-valued `spacing` and `clip: false` in the info output, including `padding: 0px` at 1446
- `overflow: clip` at 595

Cleaning these keeps the info-level output empty, which makes a real future warning visible.

---

# Answers to the outstanding questions

1. **Any `visible:` rows left that should be `if`?** None in the pane (1440..1800 audited clean).
   The rule itself is confirmed with measurements: `visible: false` reserves the row's full height
   and still counts toward `preferred-height` (60px vs 90px in `p32.slint`). See P7.
2. **Is `trace_show_all` persistence across selections intended?** Nothing in Rust controls it
   (`set_trace_show_all` = 0 calls), so it is accidental state leakage unless documented. Same for
   `msg_edit_displacement`. See P5.
3. **Does `set_trace_disclaimer` need clearing in `render_all`?** Yes. Only two writes exist, both
   rejection strings, and neither ever restores the default. See P3.
4. **Parent-reference audit** complete: P8. Only line 1607 is removable; all others are valid.
5. **Edition recommendation:** pin `(1, 19)` via `compile_with_config` + `with_edition`. P9.
   Verified this does not change current rendering, so it is a stability measure, not a fix.
6. **Active chip contrast:** `Theme.fg_main`, 5.87:1 vs the current 3.58:1. P12.

# Suggested order of application

1. P1 (Flickable + `clip` + minimum window size) — makes the pane usable at its own preferred size.
2. P2 (stretch chips, instance-site Move-button widths) — stops horizontal overflow.
3. P3 (disclaimer reset, then wrapping display) — stops lying to the user.
4. P4 (guarded/idempotent writes) — stops Enter clobbering the caret.
5. P5 (reset disclosure and displacement).
6. P6 + P8 (padding-based card, drop line 1607) — the structural cleanup.
7. P9 + P11 + P11b (edition, `properties_width` decision, the 205/190 pair).
8. P12..P16 (contrast, cursor, hit target, font wrapper, warning cleanup).

# Verification performed

```text
~/slint/target/release/slint-viewer --check src/mainwindow.slint      pass (info/warnings only)
```

Real-file renders, pinned snapshot, synthetic data: `1200x750` collapsed, `1200x750` expanded,
`1200x620`, `1200x1400`, `640x400`, plus default vs `--edition 1.19`.
Screenshots: `~/jcode-scratch/pin_{c,e,short,tall,min}.png`, `pin19_*.png`, `pin_tc.png`.
Isolated probes: `probe_p5` (button stretch), `p6` (edition / `if` in preferred-height),
`p7` (fixed width in narrow cell), `p8` (Rectangle clipping), `p9` (padding-based card),
`p10` (combined proposed fixes), `p11`/`p13` (Flickable clipping and scrolling),
`p12`/`p21`/`p22`/`p23` (content-height semantics),
`p14`/`p15`/`p16`/`p17`/`p18`/`p19`/`p20` (stretch vs instance-site width, unsized TouchArea,
`parent` inside a component), `p24`..`p29` (scrollbar-indicator properties, arithmetic and clamp),
`p25` (`min-width`/`min-height` vs deprecated `minimum-*` on Window),
`p30` (`parent.height - self.y` vs a named pane),
`p32`/`p33`/`vis4` (`visible:` reserves height and inflates `preferred-height`; `if` collapses),
`elide.slint` (elide truncation width), `fin.slint`/`fin2.slint` (font inheritance on
Rectangle/Window). Contrast computed directly from the `Theme` hex values.

Probe sources, screenshots and this report are under `~/jcode-scratch/`.

No project file was modified by this review.
