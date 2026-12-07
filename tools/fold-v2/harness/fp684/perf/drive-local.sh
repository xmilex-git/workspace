#!/bin/bash
# drive-local.sh: load once, then the fold before and after the port, interleaved, YCSB C and A, 3 timed rounds (the
# order of the two builds swapped in the second) and one profiled round. RESULT lines into ycsb-local-results.txt.
WS=/home/cubrid/dev/workspace; P=$WS/tools/fold-v2/harness/fp684/perf; R=$WS/.git_ignored_dir/scratch/fp684/ycsb
mkdir -p $R; cd $WS || exit 2
echo "# --- drive $(date '+%F %T') $(uptime) ---" >> $R/ycsb-local-results.txt
[ -e $R/pristine ] || bash $P/ycsb-local.sh load 2>&1 | tee -a $R/ycsb-local-results.txt
run() { bash $P/ycsb-local.sh run $1 $2 $3 2>&1 | /usr/bin/grep -E '^(RESULT|ABORT)' | tee -a $R/ycsb-local-results.txt; }
for n in 1 2 3; do
  for w in C A; do
    if [ $n = 2 ]; then order="head base"; else order="base head"; fi
    for l in $order; do run $l $w $n; done
  done
done
for w in C A; do for l in base head; do PROFILE=1 run $l $w p; done; done
echo DRIVE DONE
