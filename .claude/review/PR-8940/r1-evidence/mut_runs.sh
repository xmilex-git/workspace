#!/bin/bash
cd /home/cubrid/dev/workspace
for m in base_writer no_rcv_check no_type_check no_hdr_len_check no_len_check rcv_ignores_flag cdc_ignores_flag; do
  l=m$(echo $m | tr -d _ | cut -c1-12)
  timeout 900 bash .git_ignored_dir/scratch/pr8940/smoke/trace_run.sh $HOME/optdebug/CUBRID-PR8940-tla $l $m > .git_ignored_dir/scratch/pr8940/smoke/trace-$l.out 2>&1
  echo "== $m ($l) rc=$?: $(grep -E 'flashback updates|recovery rows|events:' .git_ignored_dir/scratch/pr8940/smoke/trace-$l.out | tr '\n' ' ')"
done
