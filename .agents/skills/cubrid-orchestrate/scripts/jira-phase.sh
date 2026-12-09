#!/bin/bash
# usage: jira-phase.sh <CBRD-KEY> <analysis|develop> [--dry-run]
# Moves my triaged issue to the status of the work phase and prints one line saying what it did:
#   analysis: Confirmed -> Analysis             (before reading, reproducing, grilling, designing)
#   develop:  Confirmed | Analysis -> Develop   (before the first edit of the fix)
# An issue assigned to someone else, not yet Confirmed, or already at or past the phase is left as it is.
set -euo pipefail
key="${1:?CBRD key required}"; phase="${2:?phase required: analysis | develop}"; dry="${3:-}"
case "$phase" in analysis) target=Analysis; from="Confirmed";; develop) target=Develop; from="Confirmed Analysis";;
  *) echo "ERROR: phase must be analysis or develop" >&2; exit 2;; esac
set -a; . ~/.config/cubrid-skills/jira.env; set +a
B=https://jira.cubrid.org   # never http: the redirect turns POST into GET and answers 200
api() { # api METHOD PATH [json]; prints the body, fails on a non-2xx status
  curl -sS -f -u "$JIRA_USERNAME:$JIRA_PASSWORD" -X "$1" -H 'Content-Type: application/json' \
    -H 'X-Atlassian-Token: no-check' ${3:+--data "$3"} "$B$2"
}
read -r status assignee < <(api GET "/rest/api/2/issue/$key?fields=status,assignee" |
  jq -r '.fields|"\(.status.name|gsub(" ";"_")) \(.assignee.name // "-")"')
if [ "$assignee" != "$JIRA_USERNAME" ]; then
  echo "$key: left as it is (assignee $assignee, status $status)"; exit 0
fi
case " $from " in *" $status "*) ;; *) echo "$key: left as it is (status $status, phase $phase)"; exit 0;; esac
id=$(api GET "/rest/api/2/issue/$key/transitions" | jq -r --arg t "$target" '[.transitions[]|select(.to.name==$t)|.id][0] // ""')
[ -n "$id" ] || { echo "ERROR: $key has no transition from $status to $target" >&2; exit 1; }
if [ -n "$dry" ]; then echo "$key: would move $status -> $target (transition $id)"; exit 0; fi
api POST "/rest/api/2/issue/$key/transitions" "{\"transition\":{\"id\":\"$id\"}}" >/dev/null
now=$(api GET "/rest/api/2/issue/$key?fields=status" | jq -r .fields.status.name)
[ "$now" = "$target" ] || { echo "ERROR: $key is $now after the transition, not $target" >&2; exit 1; }
echo "$key: $status -> $target"
