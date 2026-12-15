#!/bin/bash
# usage: watch.sh — the orchestrator runs it with run_in_background; it ends as soon as a work session this
# orchestrator opened has stopped (its turn ended, it blocked, hit an error or exited) in a state not reported
# before, printing "<name> <address> <status> <msg>" per such session; the orchestrator reads each screen, acts, and
# starts watch.sh again (P42). A Claude session whose turn ended while one of its background shells still runs shows
# hc status "working" with msg "N shell(s) still running": that counts as stopped too (P44). The notifier and the
# tick terminal are left out.
set -uo pipefail
test -n "${HC_TERMINAL_ID:-}" || { echo "watch: not inside hc" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
seen="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}/watch-seen"
touch "$seen"
while true; do
  out=""
  for t in $(hc ls --all --json | jq -r --arg p "$HC_TERMINAL_ID" \
      '.terminals[] | select(type == "object" and .parent == $p and .name != "notifier" and .name != "tick") | .address'); do
    line=$(hc get "$t" 2>/dev/null | jq -r 'select(.state != "live"
        or ((.status.state // "") | test("^(done|idle|blocked|error)$"))
        or ((.status.msg // "") | test("shells? still running")))
      | "\(.name // "-") \(.address) \(.status.state // .state) \(.status_ms // .finished_ms)\t\(.status.msg // "")"')
    [ -n "$line" ] || continue
    key="$t $(cut -d' ' -f4 <<<"${line%%$'\t'*}")"
    /usr/bin/grep -qxF "$key" "$seen" && continue
    echo "$key" >> "$seen"
    out+="$line"$'\n'
  done
  if [ -n "$out" ]; then printf '%s' "$out"; exit 0; fi
  # a child's turn end, block, error or exit ends this early; the timeout bounds a missed or status-only change
  hc wait "$HC_TERMINAL_ID" --children any --timeout 60 >/dev/null 2>&1; sleep 2
done
