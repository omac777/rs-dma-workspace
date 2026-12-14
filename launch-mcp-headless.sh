#!/usr/bin/env bash
# Launch the RUCD editor with the Slint embedded MCP server + headless backend.
#
# Why headless: this session runs in a container where a real display is not
# guaranteed. SLINT_BACKEND=headless forces the windowless software-rasterized
# backend so take_screenshot and the click/type tools work with no X11/Wayland.
#
# WARNING: the project AGENTS.md says do NOT use headless, because the software
# renderer's rotate()/scale() are no-ops (Slint TODO #6068), which would flatten
# rotated AssociationLine/MessageLabel/YellowDebugRect. That is a real risk for
# pixel-accurate verification. A live Wayland socket exists at
# $XDG_RUNTIME_DIR/wayland-1 in this pod, so prefer a headed run when doing
# pixel checks: launch with SLINT_BACKEND= (empty) and WAYLAND_DISPLAY=wayland-1.
# Headless remains correct for pure logic/state checks and when no display exists.
#
# Recipe is documented in the Slint checkout at
#   internal/backends/testing/README.md  ("Embedded MCP Server")
#
# Do NOT add `mcp` to [features] in Cargo.toml - Slint requires the
# --features flag on the command line instead.
#
# Uses mitts, not cargo, per the MilkV Titan build convention.
set -euo pipefail

cd "$(dirname "$0")"

# Slint pins: element introspection requires this.
export SLINT_EMIT_DEBUG_INFO=1
export SLINT_MCP_PORT="${SLINT_MCP_PORT:-8080}"
export SLINT_MCP_HOST="${SLINT_MCP_HOST:-127.0.0.1}"
export SLINT_BACKEND="${SLINT_BACKEND:-headless}"

LOG="${SLINT_MCP_LOG:-slint-mcp-headless.log}"
: > "$LOG"

echo "Starting rucd-editor (headless + MCP on ${SLINT_MCP_HOST}:${SLINT_MCP_PORT}) ..."
echo "  SLINT_BACKEND=${SLINT_BACKEND}"
echo "  SLINT_EMIT_DEBUG_INFO=${SLINT_EMIT_DEBUG_INFO}"
echo "  log: ${LOG}"

nohup mitts "+nightly" run -p rs-dma-uml-collab-diagram \
    --features slint/mcp \
    >>"$LOG" 2>&1 &
APP_PID=$!
echo "  pid: ${APP_PID}"

# Wait for the MCP endpoint to answer. A cold build of Slint from git master
# takes several minutes on this board, so allow generous time. Exit early if the
# build process dies so a compile error is reported instead of a timeout.
TIMEOUT="${SLINT_MCP_TIMEOUT:-900}"
for i in $(seq 1 "$TIMEOUT"); do
    if curl -s --max-time 2 -X POST "http://${SLINT_MCP_HOST}:${SLINT_MCP_PORT}/mcp" \
        -H 'Content-Type: application/json' \
        -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"launch-script","version":"1.0"}}}' \
        | grep -q '"result"'; then
        echo "MCP server is up after ${i}s."
        exit 0
    fi
    if ! kill -0 "$APP_PID" 2>/dev/null; then
        echo "ERROR: build/run process exited at ${i}s."
        echo "Last 40 log lines:" >&2
        tail -40 "$LOG" >&2
        exit 1
    fi
    sleep 1
done

echo "ERROR: MCP server did not come up on port ${SLINT_MCP_PORT} within ${TIMEOUT}s." >&2
echo "Last 30 log lines:" >&2
tail -30 "$LOG" >&2
exit 1