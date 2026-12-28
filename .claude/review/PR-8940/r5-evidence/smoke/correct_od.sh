#!/bin/bash
# r5 correctness on head c862e3677d optdebug: flashback + kill -9 recovery (trace_run, trace_mid), mixed-format recovery
cd /home/cubrid/dev/workspace
O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out; S4=.git_ignored_dir/scratch/pr8940/r5/smoke
timeout 1500 bash $S4/trace_run.sh /home/cubrid/optdebug/CUBRID-PR8940 r5od > $O/correct-od.out 2>&1
timeout 1500 bash $S4/trace_mid.sh /home/cubrid/optdebug/CUBRID-PR8940 r5odm > $O/correct-odm.out 2>&1
timeout 1500 bash $S4/mixed.sh > $O/mixed.out 2>&1
for f in correct-od correct-odm mixed; do echo "== $f"; grep -vE '^RESULT: OK' $O/$f.out; done
