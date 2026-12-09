#!/bin/bash
# gate.sh: the gate of map ticket #664 (develop merge 7ccb5bc867) on the two installs already built: the statement
# cache smoke on optdebug, release and under the memory check, its OBS lines (cases 1-3) against the develop CAS run
# (m664/smoke-develop.log, from m664/develop-baseline.sh), then the earlier gate chain (m661/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
cd $WS || exit 2
FAIL=0
for m in optdebug release; do
  TAG=gate-$m bash $S/m664/smoke/smoke_m664.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m664/smoke-gate-$m.log 2>&1
  rc=$?; echo "m664 $m rc=$rc $(tail -n 1 $S/m664/smoke-gate-$m.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf TAG=gate-mc bash $S/m664/smoke/smoke_m664.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m664/smoke-gate-mc.log 2>&1
rc=$?; echo "m664 mc rc=$rc $(tail -n 1 $S/m664/smoke-gate-mc.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
for t in optdebug release mc; do
  n=$(diff <(/usr/bin/grep '^OBS' $S/m664/smoke-develop.log) <(/usr/bin/grep '^OBS' $S/m664/smoke-gate-$t.log | /usr/bin/grep -v '^OBS c4') | /usr/bin/grep -c '^[<>]')
  echo "m664 $t vs develop CAS: $(/usr/bin/grep -c '^OBS' $S/m664/smoke-develop.log) OBS lines, $n differ"; [ "$n" = 0 ] || FAIL=$((FAIL+1))
done
bash $S/m661/gate.sh > $S/m664/regress-gate.out 2>&1; rc=$?; echo "m661/gate rc=$rc"; cat $S/m664/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "listeners left: $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | wc -l)"
echo "M664_GATE_FAIL=$FAIL"
exit $FAIL
