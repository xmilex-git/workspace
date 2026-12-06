#!/bin/bash
# usage: open-session.sh <name> [claude args...] — open a herdr tab labelled <name>, start claude in it as session
# <name> (herdr agent name and Claude session name both <name>), wait until it is ready, print its pane id
set -euo pipefail
name="${1:?usage: open-session.sh <name> [claude args...]}"; shift
test "${HERDR_ENV:-}" = 1 || { echo "open-session: not inside herdr" >&2; exit 2; }
if pane=$(herdr agent get "$name" 2>/dev/null | jq -er .result.agent.pane_id); then
  echo "open-session: $name already lives in $pane" >&2; echo "$pane"; exit 0
fi
root=$(cd "$(dirname "$0")/../../../.." && pwd)
pane=$(herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd "$root" --label "$name" --no-focus | jq -er .result.root_pane.pane_id)
# herdr agent start refuses a zsh-nix pane ("not an available shell", P1): run claude as a command, then name the agent
herdr pane run "$pane" "claude --dangerously-skip-permissions -n $name $*" >/dev/null
for _ in $(seq 90); do
  herdr agent get "$pane" >/dev/null 2>&1 && break
  sleep 1
done
herdr agent rename "$pane" "$name" >/dev/null
herdr agent wait "$name" --timeout 60000 >/dev/null
echo "$pane"
