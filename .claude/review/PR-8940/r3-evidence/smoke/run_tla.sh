#!/bin/bash
# r3 instrumented build (0e30e8d826 + TLATRACE, ~/optdebug/CUBRID-PR8940-tla, port 1706): trace runs, code mutants, per-record LZ4 lengths
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out
S3=.git_ignored_dir/scratch/pr8940/r3/smoke
for m in none base_writer rcv_ignores_flag cdc_ignores_flag; do
  l=u$(echo $m | tr -d '_' | cut -c1-10); [ $m = none ] && l=urun1
  mm=$m; [ $m = none ] && mm=
  timeout 1200 bash $S3/trace_run.sh $T $l $mm > $O/trace-$l.out 2>&1
  cp $R/tr-$l/trace.log $O/trace-$l.log 2>/dev/null
  echo "== $m ($l)"; grep -vE '^RESULT: OK' $O/trace-$l.out
done
: > $O/trace-xy.log
CUBRID_TLA_TRACE=$O/trace-xy.log timeout 2400 bash $S3/small_probe2.sh $T ut > $O/small2-ut.out 2>&1
CUBRID_TLA_TRACE=$O/trace-xy.log timeout 2400 bash $S3/small_probe.sh $T ut > $O/small-ut.out 2>&1
echo "== probes on tla build"; grep -hE '^[XY][0-9]' $O/small2-ut.out $O/small-ut.out
