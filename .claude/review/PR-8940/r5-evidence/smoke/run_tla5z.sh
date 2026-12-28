#!/bin/bash
# r5: the Z trace run and its r4-rule code mutant again (b kept at 200 characters so every record passes log_Zip_min_size_to_compress)
cd /home/cubrid/dev/workspace
T=/home/cubrid/optdebug/CUBRID-PR8940-tla; R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out
S4=.git_ignored_dir/scratch/pr8940/r5/smoke
one () { local script=$1 l=$2 m=$3
  timeout 1500 bash $S4/$script.sh $T $l $m > $O/trace-$l.out 2>&1
  cp $R/tr-$l/trace.log $O/trace-$l.log 2>/dev/null
  echo "== $script ${m:-none} ($l)"; grep -vE '^RESULT: OK' $O/trace-$l.out; }
one trace_z r5run3 ""
one trace_z r5mclip no_clip,tie_body
