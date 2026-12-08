#!/bin/bash
# perf-hook.sh <tag>: HOOK of m662/ycsb-node.sh — profile cub_server for 30 s, 20 s into the run (a run apart from
# the timed ones), keep a flat symbol table and the lines of the request-end interrupt clear.
T=$1; R=$(cd .. && pwd); mkdir -p $R/tmp
sleep 20
perf record --no-buildid-cache -F 499 -g -p $(pgrep -x cub_server) -o $R/tmp/$T.perf.data -- sleep 30 > $T.perf-record.out 2>&1
perf report --no-children --stdio -g none --percent-limit 0.3 -i $R/tmp/$T.perf.data 2> $T.perf-report.err | grep -v '^$' | head -150 > $T.perf-flat.txt
perf report --no-children --stdio -g none --percent-limit 0 -i $R/tmp/$T.perf.data 2>/dev/null | grep -E 'logtb_find_thread|logtb_set_tran_index_interrupt|registry_request_end' | head -20 > $T.perf-grep.txt
