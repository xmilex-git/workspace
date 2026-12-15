#!/bin/bash
# regenerate the ClassLockFp path files from the newest tla-check run
cd /home/cubrid/dev/workspace
R=$(ls -td .git_ignored_dir/scratch/tla/CBRD-27430-fp684-* | head -1)
O=${1:-.git_ignored_dir/scratch/fp684/paths}
for c in docs/tla/CBRD-27430-fp684/ClassLockFp.witness-*.cfg docs/tla/CBRD-27430-fp684/ClassLockFp.mutant-*.cfg; do
  n=$(basename $c .cfg)
  [ -f $R/$n.log ] || continue
  tools/tla/tla2path $R/$n.log $c -o $O/$n.path >/dev/null || echo "FAIL $n"
done
echo "from $R"
