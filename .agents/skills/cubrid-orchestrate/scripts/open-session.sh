#!/bin/bash
# usage: open-session.sh <name> [claude args...] — start claude through the teamclaude proxy (P41) as session <name>
# in an hc terminal of the same name (the name is its address and its Claude session name), a child of this one that
# outlives it; wait until it is ready and print its address
set -euo pipefail
name="${1:?usage: open-session.sh <name> [claude args...]}"; shift
test -n "${HC_TERMINAL_ID:-}" || { echo "open-session: not inside hc" >&2; exit 2; }
if t=$(hc get "$name" 2>/dev/null | jq -er 'select(.state == "live") | .address'); then
  echo "open-session: $name already lives in $t" >&2; echo "$t"; exit 0
fi
root=$(cd "$(dirname "$0")/../../../.." && pwd)
t=$(hc run --bg --outlive-parent --label orch=session --name "$name" --cwd "$root" \
  teamclaude run -- --dangerously-skip-permissions -n "$name" "$@" | jq -er .address)
hc wait "$t" --timeout 90 >/dev/null
echo "$t"
