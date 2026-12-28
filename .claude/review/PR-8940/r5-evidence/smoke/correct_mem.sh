#!/bin/bash
# r5 memory check: the same smoke on an optdebug install copy with use_system_malloc=yes, MALLOC_CHECK_=3 MALLOC_PERTURB_=165
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out; S4=.git_ignored_dir/scratch/pr8940/r5/smoke
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 timeout 2400 bash $S4/trace_run.sh $R/head-od-mem r5mem > $O/correct-mem.out 2>&1
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 timeout 2400 bash $S4/trace_mid.sh $R/head-od-mem r5memm > $O/correct-memm.out 2>&1
for f in correct-mem correct-memm; do echo "== $f"; grep -vE '^RESULT: OK' $O/$f.out; done
