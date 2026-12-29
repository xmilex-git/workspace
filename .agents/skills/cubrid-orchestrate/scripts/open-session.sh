#!/bin/bash
# usage: open-session.sh <name> [claude args...] — start claude through the teamclaude proxy (P41) as session <name>
# in an hc terminal of the same name (the name is its address and its Claude session name), a child of this one that
# outlives it; wait until it is ready and print its address. The notifier (only in the sonnet mode) starts through the mail channel (ADR 0104),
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
  [ "$("$channel" mode 2>/dev/null || echo sonnet)" != decisions ] || { echo "open-session: the mode is decisions: no notifier runs, the orchestrator session receives (mail-channel on)" >&2; exit 2; }
  cmd=("$channel" notifier "$root")
fi
t=$(hc run --bg --outlive-parent --label orch=session --name "$name" --cwd "$root" "${cmd[@]}" -n "$name" "$@" | jq -er .address)
if [ -n "$channel" ]; then
  "$(dirname "$0")/confirm-channel.sh" "$t" || exit 3
fi
hc wait "$t" --timeout 90 >/dev/null
echo "$t"
