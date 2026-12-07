#!/bin/bash
# ycsb-drive.sh <run-id> <rounds> <sha develop> <sha fold-before> <sha fold-after>: map ticket #683 — develop CAS, the
# fold before the optimizations and the fold after them, interleaved on one perf node, workload C then A per round
# (m662/ycsb-node.sh: 1M rows, 100 threads, 120 s). RESULT lines into opt683/ycsb-results.txt. Stops at 21:40.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/opt683/fold-v2/opt683; P=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
R=${1:?run}; ROUNDS=${2:?rounds}; SD=${3:?}; SB=${4:?}; SA=${5:?}
cd $WS || exit 2
for n in $(seq 1 $ROUNDS); do
  for w in C A; do
    for l in develop before after; do
      [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time"; exit 0; }
      case $l in develop) sha=$SD; f=0;; before) sha=$SB; f=1;; after) sha=$SA; f=1;; esac
      $P exec $R $sha "FOLD=$f bash ../ycsb-node.sh run $l $w $n" > $D/ycsb-$l-$w-$n.exec 2>&1
      /usr/bin/grep -E '^(RESULT|ABORT)' $D/ycsb-$l-$w-$n.exec | tee -a $D/ycsb-results.txt
    done
  done
done
echo DRIVE DONE
