#!/bin/bash
# drive-local.sh: load once, then the fold before and after the fix, interleaved, YCSB C and A, 3 timed rounds (the
# order of the two builds swapped in the second) and one profiled round of C. RESULT lines into ycsb-local-results.txt,
# the profiled rounds' share of logtb_find_thread_by_tran_index into perf-<side>-C.txt.
WS=/home/cubrid/dev/workspace; P=$WS/tools/fold-v2/harness/r690; R=$WS/.git_ignored_dir/scratch/ws690/ycsb
L=$WS/.git_ignored_dir/scratch/ws690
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
for l in base head; do
  PROFILE=1 run $l C p
  # perf reads the symbols from the library in the prefix: put the side's own copy there for the report
  cp -p $L/lib-$([ $l = base ] && echo before || echo after)/libcubrid.so.11.5 $HOME/release/CUBRID-cas-fold-v2/lib/
  perf report -i $R/out/$l-C-p.perf.data --no-children --sort symbol -g none 2> /dev/null | /usr/bin/grep -v '^#' | /usr/bin/grep -v '^$' | head -40 > $R/perf-$l-C.txt
  echo "PERF $l C logtb_find_thread_by_tran_index: $(/usr/bin/grep -m1 'logtb_find_thread_by_tran_index' $R/perf-$l-C.txt || echo 'not in the top 40')" | tee -a $R/ycsb-local-results.txt
done
cp -p $L/lib-after/libcubrid.so.11.5 $HOME/release/CUBRID-cas-fold-v2/lib/
echo DRIVE DONE
