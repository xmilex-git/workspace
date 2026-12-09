#!/bin/bash
# trace_data.sh: the corrupted runs of docs/tla/CBRD-27430-kill/traces and the data module of KillWakeTrace.
#   sleep-kill-wake-dropped : the killer's wake is missing, so the sleeper's "Woken" has no wake before it
#   longq-kill-count-flipped: the killer's count says the opposite of where the session thread is
#   idle-kill-eof-first     : the end of file comes before the shutdown of the socket (events renumbered)
#   stop-abort-flipped      : the aborter starts the abort on a count of 1
#   stop-abort-pool-only    : recorded, not made: the build with CUBRID_TLA_MUTANT=pool_only (the count leaves session
#                             threads out) aborts under the session thread's request
set -eu
WS=/home/cubrid/dev/workspace; T=$WS/docs/tla/CBRD-27430-kill/traces
/usr/bin/grep -v 'a=KWake ' $T/sleep-kill.log > $T/sleep-kill-wake-dropped.log
awk '/a=KCount/ && !d {if ($0 ~ /n=0/) sub(/n=0/, "n=1"); else sub(/n=[0-9]+/, "n=0"); d=1} {print}' $T/longq-kill.log > $T/longq-kill-count-flipped.log
python3 - $T/idle-kill.log > $T/idle-kill-eof-first.log <<'PY'
import re, sys
ev = [l.rstrip("\n") for l in open(sys.argv[1])]
k = next(i for i, l in enumerate(ev) if "a=KShut" in l); e = next(i for i, l in enumerate(ev) if "a=Eof" in l)
ev.insert(k, ev.pop(e))
for n, l in enumerate(ev, 1):
    print(re.sub(r"seq=\d+", "seq=%d" % n, l))
PY
awk '/a=AAct/ && /abort=0/ && !d {sub(/abort=0/, "abort=1"); d=1} {print}' $T/stop-abort.log > $T/stop-abort-flipped.log
cd $WS && tools/tla/trace2tla KillWakeTraceData SleepKillRun=docs/tla/CBRD-27430-kill/traces/sleep-kill.log \
  LongqKillRun=docs/tla/CBRD-27430-kill/traces/longq-kill.log IdleKillRun=docs/tla/CBRD-27430-kill/traces/idle-kill.log \
  StopAbortRun=docs/tla/CBRD-27430-kill/traces/stop-abort.log \
  SleepKillWakeDroppedRun=docs/tla/CBRD-27430-kill/traces/sleep-kill-wake-dropped.log \
  LongqKillCountFlippedRun=docs/tla/CBRD-27430-kill/traces/longq-kill-count-flipped.log \
  IdleKillEofFirstRun=docs/tla/CBRD-27430-kill/traces/idle-kill-eof-first.log \
  StopAbortFlippedRun=docs/tla/CBRD-27430-kill/traces/stop-abort-flipped.log \
  StopAbortPoolOnlyRun=docs/tla/CBRD-27430-kill/traces/stop-abort-pool-only.log > docs/tla/CBRD-27430-kill/KillWakeTraceData.tla
wc -l docs/tla/CBRD-27430-kill/KillWakeTraceData.tla
