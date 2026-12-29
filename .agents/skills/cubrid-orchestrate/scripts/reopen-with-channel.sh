#!/bin/bash
# usage: reopen-with-channel.sh — run in the orchestrator session when `mail-channel on` says that it has no channel: when the
# turn has ended, this session exits and the same conversation opens again with the mail channel, in the same hc terminal.
# Two processes never hold one conversation: the new one starts only after the old process is gone, and this script never kills
# it. It needs a terminal that is a shell; in another one it prints what the user has to do. End the turn after this script.
# $REOPEN_THEN: what is typed when the session is there again (default /cubrid-orchestrate). The log: reopen.log beside the
# orchestrator file
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; root=$(cd "$here/../../../.." && pwd)
bin="${MAIL_CHANNEL_BIN:-$HOME/mail-channel/target/release/mail-channel}"
state="${ORCH_STATE_DIR:-$root/.git_ignored_dir/scratch/orchestrate}"; mkdir -p "$state"
say() { echo "$(date '+%F %T') $*"; }
info() { jq -r "$2 // empty" "$HOME/.claude/sessions/$1.json" 2>/dev/null; }
send() { HC_TERMINAL_ID='' HC_SCOPE='' hc send "$t" "$1" >/dev/null; }

if [ "${1:-}" != --go ]; then
  t="${HC_TERMINAL_ID:?reopen: not inside hc}"; pid="${CLAUDE_PID:?reopen: not inside a Claude session}"
  id=$(info "$pid" .sessionId); [ -n "$id" ] || { echo "reopen: no session of pid $pid" >&2; exit 1; }
  "$bin" mode >/dev/null 2>&1 || { echo "reopen: $bin does not know the two modes: build it first" >&2; exit 1; }
  if [ "$(hc get "$t" | jq -r '.pid == .foreground.pid')" != false ]; then
    echo "reopen: the terminal $t ends with this session, so nothing was done. The user types /exit here, and then in a shell of hc: $(printf '%q ' "$bin" orchestrator "$root" --resume "$id")"; exit 1
  fi
  setsid nohup bash "$0" --go "$t" "$pid" "$id" >> "$state/reopen.log" 2>&1 < /dev/null &
  echo "reopen: the conversation $id opens again when this turn has ended (log $state/reopen.log). End the turn now."; exit 0
fi

t="$2"; pid="$3"; id="$4"
born=$(cut -d' ' -f22 "/proc/$pid/stat"); alive() { [ "$(cut -d' ' -f22 "/proc/$pid/stat" 2>/dev/null)" = "$born" ]; }
# a shell of the session that runs in the background shows as working, with "still running"
rest() { hc get "$t" | jq -e '(.status.state // "" | test("^(done|idle)$")) or (.status.msg // "" | test("still running"))' >/dev/null; }
name=$(info "$pid" .name)
model=$(tr '\0' '\n' < "/proc/$pid/cmdline" | grep -A1 -x -- '--model' | sed -n 2p)
say "terminal $t, pid $pid, conversation $id"
n=0; for _ in $(seq 300); do if rest; then n=$((n + 1)); else n=0; fi; [ $n -ge 3 ] && break; sleep 2; done
[ $n -ge 3 ] || { say "the turn did not end in 10 minutes: nothing was done"; exit 1; }
send /exit || { say "hc did not send /exit: nothing was done"; exit 1; }
asked=""
for _ in $(seq 60); do
  alive || break
  s=$(hc read "$t" | tail -25)
  if [ -z "$asked" ] && grep -q 'Background work is running' <<<"$s" && grep -q '❯ 1\. Exit and stop tasks' <<<"$s"; then
    say "stops with the session: $(sed -n '/will stop when you exit/,/❯ 1/p' <<<"$s" | sed '1d;$d' | tr -s ' \n' ' ')"
    hc keys "$t" enter >/dev/null; asked=1
  fi
  sleep 1
done
alive && { say "the old process $pid still lives: the conversation was not opened again"; exit 1; }
for f in "$HOME"/.claude/sessions/*.json; do
  p=$(basename "$f" .json); [ "$(jq -r .sessionId "$f" 2>/dev/null)" = "$id" ] && [ -d "/proc/$p" ] && { say "pid $p holds the conversation: not opened again"; exit 1; }
done
for _ in $(seq 20); do [ "$(hc get "$t" | jq -r '.pid == .foreground.pid')" = true ] && break; sleep 0.5; done
[ "$(hc get "$t" | jq -r '.pid == .foreground.pid')" = true ] || { say "another program runs in $t: not opened again"; exit 1; }
args=("$bin" orchestrator "$root" --resume "$id"); [ -z "$name" ] || args+=(-n "$name"); [ -z "$model" ] || args+=(--model "$model")
send "$(printf '%q ' "${args[@]}")"
"$here/confirm-channel.sh" "$t" || { say "the start waits on a dialog"; exit 3; }
for _ in $(seq 60); do rest && break; sleep 1; done
send "${REOPEN_THEN:-/cubrid-orchestrate}"; say "opened again"
