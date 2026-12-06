#!/bin/bash
# usage: tick.sh [seconds] — runs in the tick tab: every <seconds> (default 600) clear the notifier session and type
# one notify tick into it; a notifier that is busy, blocked or gone for 3 ticks raises a herdr notification
set -uo pipefail
every="${1:-600}"; misses=0
while true; do
  st=$(herdr agent get notifier 2>/dev/null | jq -r '.result.agent.agent_status // "missing"')
  [ -n "$st" ] || st=missing
  case "$st" in
    idle|done)
      # /clear never turns the agent "working", so --wait would report agent_prompt_stalled (P2)
      herdr agent prompt notifier "/clear" >/dev/null 2>&1
      sleep 3
      herdr agent prompt notifier "/cubrid-orchestrate-notify" >/dev/null 2>&1 && misses=0 || misses=$((misses + 1)) ;;
    *) misses=$((misses + 1)) ;;
  esac
  echo "$(date '+%F %T') notifier=$st misses=$misses"
  if [ "$misses" -ge 3 ]; then
    herdr notification show "cubrid-orchestrate: notifier stuck" --body "notifier is $st for $misses ticks" --sound request >/dev/null 2>&1
  fi
  sleep "$every"
done
