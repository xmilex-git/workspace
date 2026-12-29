#!/bin/bash
# usage: watch.sh — the orchestrator runs it with run_in_background; it ends as soon as a work session this
# orchestrator opened has really stopped in a state not reported before, printing "<name> <address> <status> <msg>"
# per such session; the orchestrator reads each screen, acts, and starts watch.sh again (P42). Really stopped: the
# terminal exited, or hc shows it blocked or in error, or its turn ended (done/idle, or "N shell(s) still running",
# P44) while no background shell of its own runs — a session waiting on its own build or test is left alone until
# that shell ends (P46). A session named in the file `paused` is reported only when it blocks, fails or exits (P60).
# The notifier is not a work session: it is reported when its terminal is gone or blocked, when the mail channel has
# no connection for 5 minutes, or when its daily /clear did not run (P59). In the decisions mode there is no notifier: the mail
# channel of the orchestrator itself is reported. A process of this user above 40 GB is
# reported one time (cubrid-diagnose P47).
set -uo pipefail
test -n "${HC_TERMINAL_ID:-}" || { echo "watch: not inside hc" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
state="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}"; seen="$state/watch-seen"
touch "$seen" "$state/notifier-seen" "$state/mem-seen"
notifier() {  # one line when something is wrong that was not wrong at the last look
  local st why="" mail name=notifier bin="${MAIL_CHANNEL_BIN:-$HOME/mail-channel/target/release/mail-channel}"
  st=$(hc get notifier 2>/dev/null | jq -r 'if .state == "live" then (.status.state // "starting") else "gone" end'); [ -n "$st" ] || st=gone
  mail=$("$bin" status 2>&1 | sed -n '1{/^ok$/!p}')
  [ "$("$bin" mode 2>/dev/null)" != decisions ] || { name=mail-channel; st=decisions; }
  case "$st" in gone|blocked|error) why="terminal $st" ;; *) why="$mail" ;; esac
  [ "$why" = "$(cat "$state/notifier-seen")" ] && return
  printf '%s' "$why" > "$state/notifier-seen"; [ -z "$why" ] || echo "$name - $why"
}
memory() {
  ps -u "$(id -u)" -o pid=,rss=,comm= | awk '$2 > 40 * 1048576' | while read -r pid rss comm; do
    /usr/bin/grep -qxF "$pid" "$state/mem-seen" && continue
    echo "$pid" >> "$state/mem-seen"; echo "memory: pid $pid ($comm) holds $((rss / 1048576)) GB"
  done
}
# Claude's Bash tool runs every command, foreground or background, as a shell that sources its shell snapshot
bg_shells() {
  ps -e -o pid=,ppid=,args= | awk -v root="$1" 'BEGIN { s[root] = 1 }
    { pid[NR] = $1; pp[NR] = $2; a[NR] = $0 }
    END { ch = 1; while (ch) { ch = 0; for (i = 1; i <= NR; i++) if (s[pp[i]] && !s[pid[i]]) { s[pid[i]] = 1; ch = 1 } }
          n = 0; for (i = 1; i <= NR; i++) if (s[pid[i]] && a[i] ~ /shell-snapshots\/snapshot-/) n++; print n }'
}
while true; do
  out=$(notifier; memory); out=${out:+$out$'\n'}
  for t in $(hc ls --all --json | jq -r --arg p "$HC_TERMINAL_ID" \
      '.terminals[] | select(type == "object" and .parent == $p and .name != "notifier" and .name != "mail") | .address'); do
    g=$(hc get "$t" 2>/dev/null) || continue
    kind=$(jq -r 'if .state != "live" then "exit"
        elif ((.status.state // "") | test("^(blocked|error)$")) then "alert"
        elif ((.status.state // "") | test("^(done|idle)$")) or ((.status.msg // "") | test("shells? still running")) then "turn"
        else "busy" end' <<<"$g")
    [ "$kind" = busy ] && continue
    [ "$kind" = turn ] && /usr/bin/grep -qxF "$(jq -r '.name // "-"' <<<"$g")" "$state/paused" 2>/dev/null && continue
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
