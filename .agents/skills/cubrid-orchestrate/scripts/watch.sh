#!/bin/bash
# usage: watch.sh — the orchestrator runs it with run_in_background; it ends as soon as a work session this
# orchestrator opened stops working (its turn ended, it blocked, hit an error or exited) in a turn not reported
# before, printing "<name> <address> turn=<n> <status>" per such session; the orchestrator reads each screen, acts,
# and starts watch.sh again (P42). The notifier and the tick terminal are left out.
set -uo pipefail
test -n "${HC_TERMINAL_ID:-}" || { echo "watch: not inside hc" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
seen="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}/watch-seen"
touch "$seen"
while true; do
  skip=" $(hc get notifier 2>/dev/null | jq -r .address) $(hc get tick 2>/dev/null | jq -r .address) "
  out=""
  while read -r t turn st; do
    [ -n "$t" ] || continue
    case "$skip" in *" $t "*) continue ;; esac
    key="$t $turn $st"
    /usr/bin/grep -qxF "$key" "$seen" && continue
    echo "$key" >> "$seen"
    out+="$(hc get "$t" 2>/dev/null | jq -r '.name // "-"') $t turn=$turn $st"$'\n'
  done < <(hc wait "$HC_TERMINAL_ID" --children any --json --timeout 600 2>/dev/null |
             jq -r '.children[]? | select(.ended == true) | "\(.terminal) \(.turn) \(.status // .reason)"')
  if [ -n "$out" ]; then printf '%s' "$out"; exit 0; fi
  sleep 5  # a wait that ended with nothing new (timeout, a message to this terminal) must not spin
done
