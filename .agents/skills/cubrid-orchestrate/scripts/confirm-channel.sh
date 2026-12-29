#!/bin/bash
# usage: confirm-channel.sh <terminal> — a session that starts with the mail channel asks about the development channel:
# confirm only the dialog that was read, for our one server (P59), and wait until the session shows that the channel is there.
# Exit 3: another dialog, or none came. open-session.sh, hc-start.sh and reopen-with-channel.sh use it
set -uo pipefail
t="${1:?usage: confirm-channel.sh <terminal>}"
ready() { grep -q 'messages from server:mail inject directly' <<<"$1"; }
confirmed=""
for _ in $(seq 80); do
  s=$(hc read "$t" 2>/dev/null | tail -60 || true)
  if [ -z "$confirmed" ] && grep -q 'WARNING: Loading development channels' <<<"$s"; then
    if grep -qE '^ *Channels: server:mail *$' <<<"$s" && grep -qE '❯ 1\. I am using this for local development' <<<"$s"; then
      hc keys "$t" enter >/dev/null; confirmed=1
    fi
  elif ready "$s"; then exit 0
  # a conversation that is opened again can have pushed the banner away: the prompt line says that the start is over
  elif [ -n "$confirmed" ] && grep -q 'bypass permissions on' <<<"$s"; then exit 0
  fi
  sleep 1
done
echo "confirm-channel: $t waits on a dialog that this script does not know: hc read $t" >&2; exit 3
