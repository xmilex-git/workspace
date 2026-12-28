#!/bin/bash
# r3 guard code mutants on the instrumented build (~/optdebug/CUBRID-PR8940-tla, port 1706): trace probe + X/Y probes per mutant
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out
S3=.git_ignored_dir/scratch/pr8940/r3/smoke
i=0
for m in no_probe_min tie_middle no_middle no_layout_check no_suffix_check; do
  i=$((i+1)); l=g$i
  timeout 1200 bash $S3/trace_run.sh $T $l $m > $O/trace-$l.out 2>&1
  cp $R/tr-$l/trace.log $O/trace-$l.log 2>/dev/null
  : > $O/trace-xy-$l.log
  CUBRID_TLA_MUTANT=$m CUBRID_TLA_TRACE=$O/trace-xy-$l.log timeout 2400 bash $S3/small_probe2.sh $T $l > $O/small2-$l.out 2>&1
  CUBRID_TLA_MUTANT=$m CUBRID_TLA_TRACE=$O/trace-xy-$l.log timeout 2400 bash $S3/small_probe.sh $T $l > $O/small-$l.out 2>&1
  echo "== $m ($l): $(grep -E 'flashback updates|recovery rows|events:' $O/trace-$l.out | tr '\n' ' ')"
  grep -hE '^[XY][0-9]' $O/small2-$l.out $O/small-$l.out | sed "s/^/   /"
done
echo "mut runs done"
