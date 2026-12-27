#!/bin/bash
# usage: pr-reply.sh <owner/repo> <PR number> <review comment id> <body file> [--dry-run] — answer one review thread. The
# first word becomes @<login> of the person who opened the thread, a bot gets no tag (P68); prints the URL of the answer
set -euo pipefail
usage="usage: pr-reply.sh <owner/repo> <PR number> <review comment id> <body file> [--dry-run]"
repo="${1:?$usage}"; pr="${2:?$usage}"; id="${3:?$usage}"; file="${4:?$usage}"; mode="${5:-}"
[ -s "$file" ] || { echo "pr-reply: no text in $file" >&2; exit 2; }
[ -z "$mode" ] || [ "$mode" = --dry-run ] || { echo "$usage" >&2; exit 2; }
c=$(gh api "repos/$repo/pulls/comments/$id")
# a review comment id is of the whole repository: the answer must not land on another PR
[ "$(jq -r '.pull_request_url | split("/")[-1]' <<<"$c")" = "$pr" ] || { echo "pr-reply: comment $id is not on PR $pr" >&2; exit 2; }
root=$(jq -r '.in_reply_to_id // .id' <<<"$c")
[ "$root" = "$id" ] || c=$(gh api "repos/$repo/pulls/comments/$root")
login=$(jq -r '.user.login' <<<"$c"); body=$(<"$file")
if [ "$(jq -r '.user.type' <<<"$c")" != Bot ] && [ "$login" != "$(gh api user --jq .login)" ] \
  && ! /usr/bin/grep -qiE "^@$login([^A-Za-z0-9-]|$)" <<<"${body%%$'\n'*}"; then
  body="@$login $body"
fi
if [ "$mode" = --dry-run ]; then printf '%s\n' "$body"; exit 0; fi
jq -n --arg b "$body" '{body: $b}' | gh api -X POST "repos/$repo/pulls/$pr/comments/$root/replies" --input - --jq .html_url
