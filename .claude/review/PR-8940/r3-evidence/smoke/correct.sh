#!/bin/bash
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out; S3=.git_ignored_dir/scratch/pr8940/r3/smoke
( timeout 1200 bash $S3/trace_run.sh /home/cubrid/optdebug/CUBRID-PR8940 r3od > $O/correct-od.out 2>&1
  timeout 1200 bash $S3/mixed.sh > $O/mixed.out 2>&1 ) &
( timeout 1200 bash $S3/trace_run.sh /home/cubrid/release/CUBRID-PR8940 r3rel > $O/correct-rel.out 2>&1 ) &
( MALLOC_CHECK_=3 MALLOC_PERTURB_=165 timeout 1800 bash $S3/trace_run.sh $R/head-od-mem r3mem > $O/correct-mem.out 2>&1 ) &
wait
for f in correct-od correct-rel correct-mem mixed; do echo "== $f"; grep -vE '^RESULT: OK' $O/$f.out; done
echo "== error logs"; for d in head-od-mem; do grep -c "ERROR CODE" $R/$d/log/server/trr3mem_*.err 2>/dev/null; done
