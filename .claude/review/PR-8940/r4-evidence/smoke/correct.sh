#!/bin/bash
# r4 correctness: flashback + kill -9 recovery on head 634c3d7ee4 optdebug, release, optdebug + system malloc; mixed-format recovery
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r4/out; S4=.git_ignored_dir/scratch/pr8940/r4/smoke
( timeout 1500 bash $S4/trace_run.sh /home/cubrid/optdebug/CUBRID-PR8940 r4od > $O/correct-od.out 2>&1
  timeout 1500 bash $S4/trace_mid.sh /home/cubrid/optdebug/CUBRID-PR8940 r4odm > $O/correct-odm.out 2>&1
  timeout 1500 bash $S4/mixed.sh > $O/mixed.out 2>&1 ) &
( timeout 1500 bash $S4/trace_run.sh /home/cubrid/release/CUBRID-PR8940 r4rel > $O/correct-rel.out 2>&1
  timeout 1500 bash $S4/trace_mid.sh /home/cubrid/release/CUBRID-PR8940 r4relm > $O/correct-relm.out 2>&1 ) &
( MALLOC_CHECK_=3 MALLOC_PERTURB_=165 timeout 2400 bash $S4/trace_run.sh $R/head-od-mem r4mem > $O/correct-mem.out 2>&1
  MALLOC_CHECK_=3 MALLOC_PERTURB_=165 timeout 2400 bash $S4/trace_mid.sh $R/head-od-mem r4memm > $O/correct-memm.out 2>&1 ) &
wait
for f in correct-od correct-odm correct-rel correct-relm correct-mem correct-memm mixed; do echo "== $f"; grep -vE '^RESULT: OK' $O/$f.out; done
echo "== error logs (mem)"; grep -c "ERROR CODE" $R/head-od-mem/log/server/trr4mem*_*.err 2>/dev/null; ls $R/head-od-mem/log/server/ 2>/dev/null | head
echo "== cores"; ls $R/tr-r4*/db/core* $R/tr-r4*/core* 2>/dev/null | head
