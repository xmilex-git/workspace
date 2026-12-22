#!/bin/bash
# usage: tick.sh [seconds] — runs in the tick terminal: every <seconds> (default 600) collect once here, and only when
# the collection has something to judge (events, a baseline, a new error) clear the notifier session and type one
# notify tick into it; a notifier that is busy, blocked or gone for 3 ticks, and a process above 40 GB, are reported to
# the orchestrator
set -uo pipefail
every="${1:-600}"; misses=0
here="$(cd "$(dirname "$0")" && pwd)"
# the repo venv (just venv): an hc terminal has no direnv, and the system python3 3.6 lacks zoneinfo (P39)
C="$here/../../../../.venv/bin/python3 $here/../../cubrid-orchestrate-notify/scripts/collect.py"
state_dir="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}"
while true; do
  st=$(hc get notifier 2>/dev/null | jq -r 'if .state == "live" then (.status.state // "starting") else "missing" end')
  [ -n "$st" ] || st=missing
  note=""
  case "$st" in
    idle|done)
      # an empty tick needs no model: commit it here and leave the notifier asleep (cubrid-orchestrate P25)
      out=$($C diff 2>/dev/null); rc=$?
      if [ "$rc" -eq 0 ] && jq -e '.baseline == false and (.events | length) == 0' <<<"$out" >/dev/null 2>&1; then
        $C commit --sent 0 >/dev/null 2>&1; misses=0; note=" events=0 (notifier not woken)"
      elif [ "$rc" -ne 0 ] && [ -n "$out" ] && jq -e '.repeat == true' <<<"$out" >/dev/null 2>&1; then  # jq 1.6 -e passes empty input
        misses=0; note=" collect error repeated (notifier not woken)"
      else
        # the notifier collects again itself: a first error must reach it as new, not as a repeat of this run's
        [ "$rc" -ne 0 ] && rm -f "$state_dir/last_error.txt"
        # a send that carries this terminal's identity arrives tagged and the slash command does not run (P37)
        HC_TERMINAL_ID= HC_SCOPE= hc send notifier "/clear" >/dev/null 2>&1
        HC_TERMINAL_ID= HC_SCOPE= hc send notifier "/cubrid-orchestrate-notify" >/dev/null 2>&1 && misses=0 || misses=$((misses + 1))
        note=" notifier woken"
      fi ;;
    *) misses=$((misses + 1)) ;;
  esac
  echo "$(date '+%F %T') notifier=$st misses=$misses$note"
  # a process of this user above 40 GB is told to the orchestrator once: nothing here needs that much (cubrid-diagnose P47)
  while read -r pid rss comm; do
    /usr/bin/grep -qxF "$pid" "$state_dir/mem-seen" 2>/dev/null && continue
    echo "$pid" >> "$state_dir/mem-seen"
    hc send "$(sed -n 's/^hc=//p' "$state_dir/orchestrator")" "[tick] memory: pid $pid ($comm) holds $((rss / 1048576)) GB" >/dev/null 2>&1
  done < <(ps -u "$(id -u)" -o pid=,rss=,comm= | awk '$2 > 40 * 1048576')
  if [ "$misses" -ge 3 ]; then
    # the orchestrator is whichever session last ran claim.sh (cubrid-orchestrate P38)
    orch=$(sed -n 's/^hc=//p' "$state_dir/orchestrator" 2>/dev/null)
    hc send "$orch" "[tick] notifier stuck: notifier is $st for $misses ticks" >/dev/null 2>&1
  fi
  sleep "$every"
done
