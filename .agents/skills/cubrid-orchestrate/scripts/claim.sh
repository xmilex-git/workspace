#!/bin/bash
# usage: claim.sh <session name> <ref> — make the calling session the orchestrator: write its Claude session name and
# ListAgents ref (the SendMessage address) and its hc terminal (the hc send address) to the orchestrator file,
# replacing whichever session held it before
set -euo pipefail
name="${1:?usage: claim.sh <session name> <ref>}"; ref="${2:?usage: claim.sh <session name> <ref>}"
test -n "${HC_TERMINAL_ID:-}" || { echo "claim: not inside hc" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
f="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}/orchestrator"
mkdir -p "$(dirname "$f")"
[ -f "$f" ] && echo "claim: previous $(tr '\n' ' ' < "$f")"
printf 'session=%s\nref=%s\nhc=%s\n' "$name" "$ref" "$HC_TERMINAL_ID" > "$f"
cat "$f"
