#!/bin/bash
# r5 instrumented build (c862e3677d + TLATRACE + code mutants, ~/optdebug/CUBRID-PR8940-tla, port 1717, supplemental_log=1): trace runs
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out
S4=.git_ignored_dir/scratch/pr8940/r5/smoke
one () { local script=$1 l=$2 m=$3
  timeout 1500 bash $S4/$script.sh $T $l $m > $O/trace-$l.out 2>&1
  cp $R/tr-$l/trace.log $O/trace-$l.log 2>/dev/null
  echo "== $script ${m:-none} ($l)"; grep -vE '^RESULT: OK' $O/trace-$l.out; }
one trace_run r5run1 ""
one trace_mid r5run2 ""
one trace_z r5run3 ""
one trace_z r5mclip no_clip,tie_body
one trace_run r5mbase base_writer
one trace_run r5mrcv rcv_ignores_flag
one trace_run r5mcdc cdc_ignores_flag
one trace_run r5mlay no_layout_check
one trace_mid r5meql middle_on_equal_length
