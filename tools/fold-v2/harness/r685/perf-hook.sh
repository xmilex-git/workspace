#!/bin/bash
# perf-hook.sh <tag>: HOOK of m662/ycsb-node.sh for #685 — 20 s into the run: vmstat for 10 s (idle, context
# switches), the server's slot counters, then a 20 s profile of cub_server with a flat symbol table.
T=$1; R=$(cd .. && pwd); mkdir -p $R/tmp
sleep 20
vmstat 1 10 > $T.vmstat.txt 2>&1
cubrid statdump ycsb 2>/dev/null | grep -E 'Num_request_(concurrency|worker)' > $T.slots.txt
P=$(pgrep -x cub_server)
grep -E 'ctxt_switches' /proc/$P/task/*/status | awk '{s[$1 ~ /nonvol/ ? "nonvol" : "vol"] += $2} END {print "ctx vol", s["vol"], "nonvol", s["nonvol"]}' > $T.ctx1.txt
perf record --no-buildid-cache -F 499 -g -p $P -o $R/tmp/$T.perf.data -- sleep 20 > $T.perf-record.out 2>&1
grep -E 'ctxt_switches' /proc/$P/task/*/status | awk '{s[$1 ~ /nonvol/ ? "nonvol" : "vol"] += $2} END {print "ctx vol", s["vol"], "nonvol", s["nonvol"]}' > $T.ctx2.txt
perf report --no-children --stdio -g none --percent-limit 0.4 --sort dso,symbol -i $R/tmp/$T.perf.data 2> $T.perf-report.err | grep -v '^$' | grep -v '^#' | head -45 > $T.perf-flat.txt
