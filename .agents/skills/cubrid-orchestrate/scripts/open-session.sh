#!/bin/bash
# usage: open-session.sh <name> [claude args...] — start claude through the teamclaude proxy (P41) as session <name>
# in an hc terminal of the same name (the name is its address and its Claude session name), a child of this one that
# outlives it; wait until it is ready and print its address. The notifier starts through the mail channel (ADR 0104),
# only from the terminal of the orchestrator; $NOTIFIER_NAME gives a test session of it another name
set -euo pipefail
name="${1:?usage: open-session.sh <name> [claude args...]}"; shift
test -n "${HC_TERMINAL_ID:-}" || { echo "open-session: not inside hc" >&2; exit 2; }
if t=$(hc get "$name" 2>/dev/null | jq -er 'select(.state == "live") | .address'); then
  echo "open-session: $name already lives in $t" >&2; echo "$t"; exit 0
fi
root=$(cd "$(dirname "$0")/../../../.." && pwd)
if [ "$name" = notifier ]; then  # a child of another terminal would end with it
  owner=$(sed -n 's/^hc=//p' "$root/.git_ignored_dir/scratch/orchestrate/orchestrator" 2>/dev/null || true)
  [ "$HC_TERMINAL_ID" = "$owner" ] || { echo "open-session: only the orchestrator terminal (${owner:-no hc= line}) starts notifier, this one is $HC_TERMINAL_ID; a test takes another name with NOTIFIER_NAME" >&2; exit 2; }
fi
cmd=(teamclaude run -- --dangerously-skip-permissions)
channel=""
if [ "$name" = "${NOTIFIER_NAME:-notifier}" ]; then
  channel="${MAIL_CHANNEL_BIN:-$HOME/mail-channel/target/release/mail-channel}"
  [ -x "$channel" ] || { echo "open-session: no mail channel at $channel: build it first (head of tools/mail-channel/src/main.rs)" >&2; exit 1; }
  cmd=("$channel" notifier "$root")
fi
t=$(hc run --bg --outlive-parent --label orch=session --name "$name" --cwd "$root" "${cmd[@]}" -n "$name" "$@" | jq -er .address)
if [ -n "$channel" ]; then
  # the start asks about the development channel: confirm only the dialog that was read, for our one server (P59)
  for _ in $(seq 60); do
    s=$(hc read "$t" 2>/dev/null || true)
    if grep -q 'WARNING: Loading development channels' <<<"$s"; then
      if grep -qE '^ *Channels: server:mail *$' <<<"$s" && grep -qE '❯ 1\. I am using this for local development' <<<"$s"; then
        hc keys "$t" enter >/dev/null; break
      fi
    elif grep -q 'messages from server:mail inject directly' <<<"$s"; then break
    fi
    sleep 1
  done
  for _ in $(seq 20); do s=$(hc read "$t" 2>/dev/null || true); grep -q 'messages from server:mail inject directly' <<<"$s" && break; sleep 1; done
  grep -q 'messages from server:mail inject directly' <<<"$s" || { echo "open-session: $t waits on a dialog that this script does not know: hc read $t" >&2; exit 3; }
fi
hc wait "$t" --timeout 90 >/dev/null
echo "$t"
