#!/bin/bash
# r4 instrumented build (634c3d7ee4 + TLATRACE + code mutants, ~/optdebug/CUBRID-PR8940-tla, port 1709): trace runs
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r4/out
S4=.git_ignored_dir/scratch/pr8940/r4/smoke
one () { local script=$1 l=$2 m=$3
  timeout 1500 bash $S4/$script.sh $T $l $m > $O/trace-$l.out 2>&1
  cp $R/tr-$l/trace.log $O/trace-$l.log 2>/dev/null
  echo "== $script ${m:-none} ($l)"; grep -vE '^RESULT: OK' $O/trace-$l.out; }
one trace_run r4run1 ""
one trace_mid r4run2 ""
one trace_run r4mbase base_writer
one trace_run r4mrcv rcv_ignores_flag
one trace_run r4mcdc cdc_ignores_flag
one trace_run r4mlay no_layout_check
one trace_mid r4meql middle_on_equal_length
