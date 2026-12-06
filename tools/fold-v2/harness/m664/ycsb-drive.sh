#!/bin/bash
# ycsb-drive.sh <run-id> <rounds>: develop CAS (b4e54adf3bb7) and fold (091df36ae9df, DIRECT_HANDOFF=ON) interleaved on one
# perf node, workload C then A per round; RESULT lines into m664/ycsb-results.txt. Stops starting runs at 21:40.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; P=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
R=${1:?run}; ROUNDS=${2:-3}
cd $WS || exit 2
for n in $(seq 1 $ROUNDS); do
  for w in C A; do
    for l in develop fold; do
      [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time"; exit 0; }
      if [ $l = fold ]; then sha=091df36ae9df; f=1; else sha=b4e54adf3bb7; f=0; fi
      $P exec $R $sha "FOLD=$f bash ../ycsb-node.sh run $l $w $n" > $S/m664/ycsb-$l-$w-$n.exec 2>&1
      /usr/bin/grep -E '^(RESULT|ABORT)' $S/m664/ycsb-$l-$w-$n.exec | tee -a $S/m664/ycsb-results.txt
    done
  done
done
echo DRIVE DONE
