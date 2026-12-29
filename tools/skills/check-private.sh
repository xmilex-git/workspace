#!/bin/bash
# usage: tools/skills/check-private.sh — fails when a tracked or staged file of this PUBLIC repository holds a private value of
# ~/mail-channel/.env, config.json, token.json or the key file of the Decisions API. It reads the values at run time and prints only the file and the key, never the value.
# Not looked for: the GitHub login, which is the owner of this repository, and settings that are the same for everybody.
set -uo pipefail
root=$(git rev-parse --show-toplevel) || exit 2
dir="${MAIL_CHANNEL_DIR:-$HOME/mail-channel}"; rc=0
[ -f "$dir/config.json" ] || [ -f "$dir/.env" ] || { echo "[OK] no private configuration on this host"; exit 0; }
values() {  # key<TAB>value
  sed -nE 's/^([A-Z_]+)=(.{4,})$/\1\t\2/p' "$dir/.env" 2>/dev/null
  local key; key=$(jq -r '.decisions.env // empty' "$dir/config.json" 2>/dev/null); key=${key:-~/gemini-decisions/.env}
  sed -nE "s/^([A-Z_]+)=[\"']?([^\"']{4,}).*$/\\1\t\\2/p" "${key/#\~/$HOME}" 2>/dev/null
  jq -r '[["mailbox.user", .mailbox.user], ["oauth.client_id", .oauth.client_id], ["oauth.tenant", (.oauth.authority // "" | sub(".*/"; ""))], ["jira.user", .jira.user], ["jira.name", .jira.name], (.mailbox.folders[]? | select(. != "INBOX") | ["mailbox.folders", .])][]
    | select(.[1] != null and (.[1] | length) > 3) | @tsv' "$dir/config.json" 2>/dev/null || echo "config.json	"
  [ ! -f "$dir/token.json" ] || jq -r 'to_entries[] | select(.key | endswith("_token")) | ["token.json " + .key, .value] | @tsv' "$dir/token.json" 2>/dev/null || echo "token.json	"
}
while IFS=$'\t' read -r key value; do
  [ -n "$value" ] || { echo "[WARN] $key is not readable"; rc=1; continue; }
  # the value goes through a pipe, not onto a command line; --cached is what the next commit has
  while IFS= read -r file; do
    [ -n "$file" ] && { echo "[WARN] private value of $key in $file"; rc=1; }
  done < <(git -C "$root" grep --cached -lIF -w -f <(printf '%s\n' "$value"))
done < <(values | sort -u)
[ "$rc" = 0 ] && echo "[OK] no private value of the mail channel in a tracked or staged file"
exit $rc
