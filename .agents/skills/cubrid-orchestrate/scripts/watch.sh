#!/bin/bash
# usage: watch.sh — the orchestrator runs it with run_in_background; it ends as soon as a work session this
# orchestrator opened has really stopped in a state not reported before, printing "<name> <address> <status> <msg>"
# per such session; the orchestrator reads each screen, acts, and starts watch.sh again (P42). Really stopped: the
# terminal exited, or hc shows it blocked or in error, or its turn ended (done/idle, or "N shell(s) still running",
# P44) while no background shell of its own runs — a session waiting on its own build or test is left alone until
# that shell ends (P46). The notifier and the tick terminal are left out.
set -uo pipefail
test -n "${HC_TERMINAL_ID:-}" || { echo "watch: not inside hc" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
seen="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}/watch-seen"
touch "$seen"
# Claude's Bash tool runs every command, foreground or background, as a shell that sources its shell snapshot
bg_shells() {
  ps -e -o pid=,ppid=,args= | awk -v root="$1" 'BEGIN { s[root] = 1 }
    { pid[NR] = $1; pp[NR] = $2; a[NR] = $0 }
    END { ch = 1; while (ch) { ch = 0; for (i = 1; i <= NR; i++) if (s[pp[i]] && !s[pid[i]]) { s[pid[i]] = 1; ch = 1 } }
          n = 0; for (i = 1; i <= NR; i++) if (s[pid[i]] && a[i] ~ /shell-snapshots\/snapshot-/) n++; print n }'
}
while true; do
  out=""
  for t in $(hc ls --all --json | jq -r --arg p "$HC_TERMINAL_ID" \
      '.terminals[] | select(type == "object" and .parent == $p and .name != "notifier" and .name != "tick") | .address'); do
    g=$(hc get "$t" 2>/dev/null) || continue
    kind=$(jq -r 'if .state != "live" then "exit"
        elif ((.status.state // "") | test("^(blocked|error)$")) then "alert"
        elif ((.status.state // "") | test("^(done|idle)$")) or ((.status.msg // "") | test("shells? still running")) then "turn"
        else "busy" end' <<<"$g")
    [ "$kind" = busy ] && continue
    [ "$kind" = turn ] && [ "$(bg_shells "$(jq -r .pid <<<"$g")")" -gt 0 ] && continue
    line=$(jq -r '"\(.name // "-") \(.address) \(.status.state // .state) \(.status_ms // .finished_ms)\t\(.status.msg // "")"' <<<"$g")
    key="$t $(cut -d' ' -f4 <<<"${line%%$'\t'*}")"
    /usr/bin/grep -qxF "$key" "$seen" && continue
    echo "$key" >> "$seen"
    out+="$line"$'\n'
  done
  if [ -n "$out" ]; then printf '%s' "$out"; exit 0; fi
  # a child's turn end, block, error or exit ends this early; the timeout bounds a missed or status-only change
  hc wait "$HC_TERMINAL_ID" --children any --timeout 60 >/dev/null 2>&1; sleep 2
done
