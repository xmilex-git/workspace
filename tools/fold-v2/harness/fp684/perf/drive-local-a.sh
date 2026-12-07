#!/bin/bash
# drive-local-a.sh: 4 more pairs of workload A (rounds 4-7, the order of the two builds swapped every round): the
# first three rounds of A swung by 50 % on both builds while other sessions compiled and ran servers.
WS=/home/cubrid/dev/workspace; P=$WS/tools/fold-v2/harness/fp684/perf; R=$WS/.git_ignored_dir/scratch/fp684/ycsb
cd $WS || exit 2
echo "# --- drive A $(date '+%F %T') $(uptime) ---" >> $R/ycsb-local-results.txt
run() { bash $P/ycsb-local.sh run $1 $2 $3 2>&1 | /usr/bin/grep -E '^(RESULT|ABORT)' | tee -a $R/ycsb-local-results.txt; }
for n in 4 5 6 7; do
  if [ $((n % 2)) = 0 ]; then order="head base"; else order="base head"; fi
  for l in $order; do run $l A $n; done
done
echo DRIVE DONE
