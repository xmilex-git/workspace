#!/bin/bash
# ind-parts.sh K: group K of 3 of LogUnit's IndInv, as 4 transition parts one after another is too slow: each part
# is its own process here, started together; prints one verdict line per part.
K="${1:?group}"; WS=/home/cubrid/dev/workspace; cd $WS || exit 2
pids=()
for p in 0 1 2 3; do
  tf="0->0|1->($(seq -s'|' $p 4 27))"
  ( TF="$tf" TMO=5400 tools/tla/apalache-split docs/tla/CBRD-27430-I9 LogUnit.apalache-indinv $K/3 2>&1 | head -40 | cut -c1-900 | sed "s/^/part $p: /" ) > .git_ignored_dir/scratch/fold-v2/r677/ind-$K-$p.out 2>&1 &
  pids+=($!)
  sleep 2
done
for pid in "${pids[@]}"; do wait $pid; done
cat .git_ignored_dir/scratch/fold-v2/r677/ind-$K-?.out
