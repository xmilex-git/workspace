#!/bin/bash
cd /home/cubrid/dev/workspace; S=.git_ignored_dir/scratch/pr8940/r7
for p in "rcv_no_rcvindex mrcv" "cdc_no_rcvindex mcdc"; do set -- $p
  timeout 1500 bash $S/smoke/trace_run.sh /home/cubrid/optdebug/CUBRID-PR8940-tla $2 $1 > $S/out/trace-$2.out 2>&1
  cp .git_ignored_dir/scratch/pr8940/runtime/tr-$2/trace.log $S/out/trace-$2.log
  echo "== $2"; /usr/bin/grep -E "flashback|recovery rows|events|FAILED|run dir" $S/out/trace-$2.out
done
