#!/bin/bash
# drive-local.sh: load once, then the fold before and with the concurrency slot, interleaved, YCSB C and A, 3 timed
# rounds (the order of the two builds swapped in the second). RESULT lines into ycsb/ycsb-local-results.txt.
WS=/home/cubrid/dev/workspace; P=$WS/.git_ignored_dir/scratch/fold-v2/r685; R=$P/ycsb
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
cp -p $P/lib-after/libcubrid.so.11.5 $HOME/release/CUBRID-cas-fold-v2/lib/
echo DRIVE DONE
