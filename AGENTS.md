# AGENTS.md

You are an expert Rust and Slint developer working on the `rs-dma-workspace`.

Read `SWARM-TEAM.md` in this directory before non-trivial work. It carries the
standing instructions: the expert roster and how to add an expert, the validated build
kit, the verification gates, how live UI verification is done over the Slint MCP server,
and the RTM semantics the editor must preserve. It supersedes anything here that is
older, and it applies to greenfield projects added under this workspace.

## Toolchain & Build Rules
- Use the build kit in `milkv-titan-f45/build/`, which drives `mitts` with the clang
  compiler and the wild linker. See `SWARM-TEAM.md` section 3 for the entry scripts.
- `RUSTUP_TOOLCHAIN=nightly`.
- The workspace contains `rs-dma-lib` (core logic) and `rs-dma-uml-collab-diagram` (Slint GUI).
- Commit the submodules first, then bump the pointer in this repo. A parent-only commit
  carries no code.

## Maintaining SWARM-TEAM.md
When the expert roster changes, a skill is added or corrected, or a standing decision is
made, update `SWARM-TEAM.md` and commit it in the same change. Then push, so the next
session and any other machine gets it. Keep it free of personal data, credentials,
network topology, and provider endpoints: this repository is public.

## UI Testing & MCP Driving
- The Slint app has a built-in MCP server for UI automation.
- To launch the app for testing, run:
  `SLINT_EMIT_DEBUG_INFO=1 SLINT_MCP_PORT=8080 cargo +nightly run -p rs-dma-uml-collab-diagram --features slint/mcp`
- `SLINT_EMIT_DEBUG_INFO=1` must be set at build time, not only at runtime: the Slint code
  generator reads it, and without it the element tree comes back unreadable.
- Do NOT set `SLINT_BACKEND=headless`. The `slint/mcp` feature pulls in `renderer-software`, and
  Slint's software renderer has `rotate()`/`scale()` as no-ops (`// TODO (#6068)`). Headless would
  silently flatten every rotated `AssociationLine`, `MessageLabel` and `YellowDebugRect`, so the
  diagram would render as horizontal bars instead of the A-B-C triangle. Let Slint pick its
  default backend (Skia/FemtoVG), which honours `transform-rotation`.
- Use the Slint MCP server tools to interact with the running app:
  - `list_windows` to find the active window.
  - `get_element_tree` and `accessibleLabel` to read state; prefer these over screenshot diffing.
  - `click_element` or `type_text` to simulate user input.
  - `get_element_properties` to verify `@testable` state.
  - Element handles go stale after any re-render, so re-query before clicking.
- After making UI changes, always rebuild, relaunch the app, and verify the change via MCP before declaring a task complete.
- Verify rendering from the captured pixels, never from the element tree alone: the tree reports the
  unrotated geometry, so a broken transform is invisible in it but obvious in a screenshot.
- A blank MCP screenshot is not by itself a rendering defect. Confirm against the element tree and
  the app's own log before concluding the UI is broken.
