#!/bin/bash
# usage: tick.sh [seconds] — runs in the tick tab: every <seconds> (default 600) collect once here, and only when the
# collection has something to judge (events, a baseline, a new error) clear the notifier session and type one notify
# tick into it; a notifier that is busy, blocked or gone for 3 ticks raises a herdr notification
set -uo pipefail
every="${1:-600}"; misses=0
here="$(cd "$(dirname "$0")" && pwd)"
C="python3 $here/../../cubrid-orchestrate-notify/scripts/collect.py"
state_dir="${ORCH_STATE_DIR:-$here/../../../../.git_ignored_dir/scratch/orchestrate}"
while true; do
  st=$(herdr agent get notifier 2>/dev/null | jq -r '.result.agent.agent_status // "missing"')
  [ -n "$st" ] || st=missing
  note=""
  case "$st" in
    idle|done)
      # an empty tick needs no model: commit it here and leave the notifier asleep (cubrid-orchestrate P25)
      out=$($C diff 2>/dev/null); rc=$?
      if [ "$rc" -eq 0 ] && jq -e '.baseline == false and (.events | length) == 0' <<<"$out" >/dev/null 2>&1; then
        $C commit --sent 0 >/dev/null 2>&1; misses=0; note=" events=0 (notifier not woken)"
      elif [ "$rc" -ne 0 ] && jq -e '.repeat == true' <<<"$out" >/dev/null 2>&1; then
        misses=0; note=" collect error repeated (notifier not woken)"
      else
        # the notifier collects again itself: a first error must reach it as new, not as a repeat of this run's
        [ "$rc" -ne 0 ] && rm -f "$state_dir/last_error.txt"
        # /clear never turns the agent "working", so --wait would report agent_prompt_stalled (P2)
        herdr agent prompt notifier "/clear" >/dev/null 2>&1
        sleep 3
        herdr agent prompt notifier "/cubrid-orchestrate-notify" >/dev/null 2>&1 && misses=0 || misses=$((misses + 1))
        note=" notifier woken"
      fi ;;
    *) misses=$((misses + 1)) ;;
  esac
  echo "$(date '+%F %T') notifier=$st misses=$misses$note"
  if [ "$misses" -ge 3 ]; then
    herdr notification show "cubrid-orchestrate: notifier stuck" --body "notifier is $st for $misses ticks" --sound request >/dev/null 2>&1
  fi
  sleep "$every"
done
