#!/bin/bash
cd /home/cubrid/dev/workspace; S=.git_ignored_dir/scratch/pr8940/r8
for p in "none t8run1" "base_writer t8base" "rcv_no_rcvindex t8rcv" "cdc_no_rcvindex t8cdc"; do set -- $p
  m=$1; [ $m = none ] && m=""
  timeout 1500 bash $S/smoke/trace_run.sh /home/cubrid/optdebug/CUBRID-PR8940-tla $2 $m > $S/out/trace-$2.out 2>&1
  cp .git_ignored_dir/scratch/pr8940/r8rt/tr-$2/trace.log $S/out/trace-$2.log
  echo "== $2"; /usr/bin/grep -E "flashback|recovery rows|events|FAILED" $S/out/trace-$2.out
done
