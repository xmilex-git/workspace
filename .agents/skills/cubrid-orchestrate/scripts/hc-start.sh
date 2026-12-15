#!/bin/bash
# usage: hc-start.sh — from a plain terminal: start teamclaude and the orchestrator session in hc terminals that
# outlive this shell (each left alone when already up), type /cubrid-orchestrate into the orchestrator, attach to it
set -euo pipefail
root=$(cd "$(dirname "$0")/../../../.." && pwd)
live() { hc get "$1" 2>/dev/null | jq -e '.state == "live"' >/dev/null; }
if ! teamclaude status >/dev/null 2>&1; then
  live teamclaude || hc run --bg --outlive-parent --name teamclaude teamclaude server --headless >/dev/null
  # the headless banner prints once the port is bound; status decides either way
  hc wait teamclaude --output "TeamClaude Proxy" --timeout 60 >/dev/null || true
  teamclaude status >/dev/null 2>&1 || { echo "hc-start: teamclaude is not up; hc read teamclaude" >&2; exit 1; }
fi
if ! live orchestrator; then
  hc run --bg --outlive-parent --name orchestrator --cwd "$root" teamclaude run -- --dangerously-skip-permissions -n orchestrator >/dev/null
  hc wait orchestrator --timeout 90 >/dev/null
  HC_TERMINAL_ID= HC_SCOPE= hc send orchestrator "/cubrid-orchestrate" >/dev/null  # untagged, so the command runs (P37)
fi
exec hc attach orchestrator
