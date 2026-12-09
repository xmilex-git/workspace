#!/bin/bash
# final.sh: the gate of map ticket #653 on the final tree: both incremental builds, the stage gates with the memory
# check (b4/gate-all.sh), the merge smoke on optdebug, release and under the memory check.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; W=$HOME/dev/cubrid-worktree/cas-fold-v2
cd $WS || exit 2
for m in optdebug release; do
  CI_GCC=host JOBS=8 WORKSPACE=$W just incr $m > $S/m653/build-final-$m.log 2>&1; echo "build $m rc=$? $(tail -1 $S/m653/build-final-$m.log | cut -c1-120)"
done
bash $S/b4/gate-all.sh m653f; echo "gate-all rc=$?"
for m in optdebug release; do
  EXPECT=1 TAG=m653f-$m bash $S/m653/smoke/smoke_m653.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m653/smoke-final-$m.log 2>&1; echo "m653 $m rc=$? $(tail -1 $S/m653/smoke-final-$m.log)"
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf EXPECT=1 TAG=m653f-mc bash $S/m653/smoke/smoke_m653.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m653/smoke-final-mc.log 2>&1; echo "m653 mc rc=$? $(tail -1 $S/m653/smoke-final-mc.log)"
diff <(/usr/bin/grep -E '^[a-z-]+: ' $S/m653/smoke-develop.log) <(/usr/bin/grep -E '^[a-z-]+: ' $S/m653/smoke-final-optdebug.log) > /dev/null && echo "optdebug vs develop: 0 lines differ"
diff <(/usr/bin/grep -E '^[a-z-]+: ' $S/m653/smoke-develop.log) <(/usr/bin/grep -E '^[a-z-]+: ' $S/m653/smoke-final-release.log) > /dev/null && echo "release vs develop: 0 lines differ"
echo "use_system_malloc left: $(/usr/bin/grep -c use_system_malloc $HOME/optdebug/CUBRID-cas-fold-v2/conf/cubrid.conf)"
bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | /usr/bin/grep . && echo "LISTENER LEFT"
ps -u $(id -u) -o pid,cmd | /usr/bin/grep '[C]UBRID-cas-fold-v2' | head -3
echo FINAL DONE
