#!/bin/bash
# r4: run2 again with the reworked trace_mid.sh, then the round 3 guards as code mutants on the size probes (tla install, port 1709)
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r4/out
S4=.git_ignored_dir/scratch/pr8940/r4/smoke
timeout 1500 bash $S4/trace_mid.sh $T r4run2b > $O/trace-r4run2b.out 2>&1
cp $R/tr-r4run2b/trace.log $O/trace-r4run2b.log
echo "== trace_mid none (r4run2b)"; grep -vE '^RESULT: OK' $O/trace-r4run2b.out
for m in probe_min_128 middle_on_equal_length suffix_gt_0; do
  l=m$(echo $m | tr -d '_' | cut -c1-6)
  CUBRID_TLA_MUTANT=$m timeout 2400 bash $S4/small_probe2.sh $T $l > $O/cm-$l-y.out 2>&1
  CUBRID_TLA_MUTANT=$m timeout 2400 bash $S4/small_probe.sh $T $l > $O/cm-$l-x.out 2>&1
  CUBRID_TLA_MUTANT=$m timeout 2400 bash $S4/hm_probe.sh $T $l > $O/cm-$l-h.out 2>&1
  echo "== code mutant $m"; grep -hE '^[XYBKN][0-9 ]' $O/cm-$l-*.out
done
