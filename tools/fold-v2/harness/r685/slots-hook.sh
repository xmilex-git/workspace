#!/bin/bash
# slots-hook.sh <tag>: HOOK of m662/ycsb-node.sh — 30 s into the run, the server's slot counters and its threads'
# context switches over 10 s (no profiler attached).
T=$1; sleep 30
cubrid statdump ycsb 2>/dev/null | grep -E 'Num_request_concurrency' | tr -s ' ' | tr '\n' ';' > $T.slots.txt
P=$(pgrep -x cub_server)
c() { grep -E '^voluntary_ctxt_switches' /proc/$P/task/*/status | awk '{s += $2} END {print s}'; }
a=$(c); sleep 10; b=$(c); echo "vol_ctx_per_s=$(( (b - a) / 10 ))" >> $T.slots.txt
