#!/usr/bin/env bash
# Starts the claude bridge, then the interactive console.
#
#   export VC_SUPABASE_EMAIL=you@example.com
#   export VC_SUPABASE_PASSWORD=...
#   ./run.sh
#
# On macOS Swift is native, so there is no container: this builds and runs directly.

set -euo pipefail
cd "$(dirname "$0")"

PORT="${VC_BRIDGE_PORT:-8765}"
MODEL="${VC_MODEL:-claude-haiku-4-5-20251001}"

bridge_health() {
    curl -sf -m 3 -X POST "http://127.0.0.1:$PORT/health" \
        -H 'Content-Type: application/json' -d '{}' 2>/dev/null || true
}

health="$(bridge_health)"

if [ -n "$health" ]; then
    # A bridge started before VC_SUPABASE_* were exported answers on the port but cannot read
    # the dataset. Reusing it silently surfaces much later as "Supabase not configured"
    # halfway through a question.
    if [ -n "${VC_SUPABASE_EMAIL:-}" ] && [[ "$health" != *'"dataset": true'* ]]; then
        echo "A bridge is already running on :$PORT without Supabase credentials."
        echo "Stop it (the window running vc_bridge.py) and rerun this script."
        exit 1
    fi
    echo "bridge already running on :$PORT"
else
    echo "starting bridge on :$PORT ..."
    python3 bridge/vc_bridge.py &
    BRIDGE_PID=$!
    # Stop the bridge we started; leave a pre-existing one alone.
    trap 'kill "$BRIDGE_PID" 2>/dev/null || true' EXIT
    sleep 2
fi

VC_BRIDGE_URL="http://127.0.0.1:$PORT" VC_MODEL="$MODEL" swift run vc-console
