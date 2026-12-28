#!/bin/bash
# usage: jira-resolve.sh <CBRD-KEY> <Required|"Not Required"> [fix version, default guava] [--dry-run]
# Walks one issue (Confirmed ->) Develop -> Handover -> Resolved as Fixed; assigns it to the caller first. JIRA wants the
# fix version in Planned Version(s) too: an empty field gets it, a field with other versions stops the script (P23).
set -euo pipefail
key="${1:?CBRD key required}"; qa="${2:?QA Scenario required: Required | Not Required}"; ver="${3:-guava}"; dry="${4:-}"
[ "$ver" = "--dry-run" ] && { dry=--dry-run; ver=guava; }
[ "$qa" = "Required" ] || [ "$qa" = "Not Required" ] || { echo "ERROR: QA Scenario must be 'Required' or 'Not Required'" >&2; exit 2; }
set -a; . ~/.config/cubrid-skills/jira.env; set +a
B=https://jira.cubrid.org   # never http: the redirect turns POST into GET and answers 200
api() { # api METHOD PATH [json]; prints body, fails unless the status is 2xx
  local m="$1" p="$2" out code
  out=$(mktemp -p "${SCRATCH:?}"); 
  code=$(curl -sS -o "$out" -w '%{http_code}' -u "$JIRA_USERNAME:$JIRA_PASSWORD" -X "$m" \
    -H 'Content-Type: application/json' -H 'X-Atlassian-Token: no-check' ${3:+--data "$3"} "$B$p")
  case "$code" in 2*) cat "$out"; rm -f "$out";; *) echo "ERROR: $m $p -> HTTP $code: $(head -c 1000 "$out")" >&2; rm -f "$out"; return 1;; esac
}
SCRATCH="$(cd "$(dirname "$0")/../../../.." && pwd)/.git_ignored_dir/scratch"; mkdir -p "$SCRATCH"
me=$(api GET /rest/api/2/myself | jq -r .name)
[ "$me" = "$JIRA_USERNAME" ] || { echo "ERROR: /myself is '$me'" >&2; exit 1; }
show() { api GET "/rest/api/2/issue/$key?fields=status,resolution,assignee,fixVersions,customfield_210565,customfield_210441" |
  jq -r '.fields|"status=\(.status.name) resolution=\(.resolution.name // "-") assignee=\(.assignee.name // "-") qa=\(.customfield_210565.value // "-") fix=\([.fixVersions[].name]|join(",")) planned=\([.customfield_210441[]?.name]|join(","))"'; }
state() { api GET "/rest/api/2/issue/$key?fields=status" | jq -r .fields.status.name; }
echo "$key before: $(show)"
[ -n "$dry" ] && { api GET "/rest/api/2/issue/$key/transitions" | jq -r '.transitions[]|"transition: \(.name|gsub("^ +| +$";"")) -> \(.to.name)"'; exit 0; }
case "$(state)" in Resolved|Closed) echo "$key already resolved: left as it is"; exit 0;; esac
planned=$(api GET "/rest/api/2/issue/$key?fields=customfield_210441" | jq -c '[.fields.customfield_210441[]?.name]')
if [ "$planned" = "[]" ]; then
  api PUT "/rest/api/2/issue/$key" "$(jq -n --arg v "$ver" '{fields:{customfield_210441:[{name:$v}]}}')" >/dev/null
  echo "$key: Planned Version(s) was empty, now $ver"
elif ! jq -e --arg v "$ver" 'index($v)' <<<"$planned" >/dev/null; then
  echo "ERROR: Planned Version(s) is $planned, the fix version is $ver: nothing changed" >&2; exit 1
fi
api PUT "/rest/api/2/issue/$key/assignee" "{\"name\":\"$me\"}" >/dev/null
step() { # step <transition name> <target status> [fields json]
  local meta id
  meta=$(api GET "/rest/api/2/issue/$key/transitions?expand=transitions.fields")
  id=$(jq -r --arg n "$1" --arg t "$2" '.transitions[]|select((.name|gsub("^ +| +$";""))==$n and .to.name==$t)|.id' <<<"$meta")
  [ -n "$id" ] || { echo "ERROR: no transition '$1' -> '$2' from $(state)" >&2; exit 1; }
  local f="${3:-}"
  if [ -n "$f" ]; then
    vid=$(jq -r --arg i "$id" --arg v "$ver" '.transitions[]|select(.id==$i)|.fields.fixVersions.allowedValues[]|select(.name==$v)|.id' <<<"$meta")
    [ -n "$vid" ] || { echo "ERROR: fix version '$ver' is not an allowed value" >&2; exit 1; }
    f=$(jq -n --arg q "$qa" --arg v "$vid" '{resolution:{name:"Fixed"},customfield_210565:{value:$q},fixVersions:[{id:$v}]}')
  fi
  api POST "/rest/api/2/issue/$key/transitions" "$(jq -n --arg i "$id" --argjson f "${f:-null}" '{transition:{id:$i}}+(if $f then {fields:$f} else {} end)')" >/dev/null
  [ "$(state)" = "$2" ] || { echo "ERROR: after '$1' the status is $(state), not $2" >&2; exit 1; }
  echo "$key: $1 -> $2"
}
case "$(state)" in Develop|Handover) ;; *) step "Start Develop" Develop;; esac   # Confirmed, Analysis, ...
[ "$(state)" = Develop ] && step "Accept the fix" Handover
[ "$(state)" = Handover ] || { echo "ERROR: unexpected status $(state)" >&2; exit 1; }
step "Check in fix" Resolved fields
echo "$key after: $(show)"
