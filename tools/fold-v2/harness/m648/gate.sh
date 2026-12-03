#!/bin/bash
# gate.sh: the gate of map ticket #648 on the two installs already built: the LOB smoke on optdebug, release and
# under the memory check, its OBS lines against the develop CAS baseline (m648/smoke-develop.log), then the
# earlier stages' gate (b5/run-gate.sh, then b5/verify-final-gate.sh: B5 smoke on optdebug, B1b with python3.11,
# the thread-entry repro).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
cd $WS || exit 2
FAIL=0
for m in optdebug release; do
  EXPECT=1 TAG=gate-$m bash $S/m648/smoke/smoke_m648.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m648/smoke-gate-$m.log 2>&1
  rc=$?; echo "m648 $m rc=$rc $(tail -n 1 $S/m648/smoke-gate-$m.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
  n=$(diff <(/usr/bin/grep '^OBS' $S/m648/smoke-develop.log) <(/usr/bin/grep '^OBS' $S/m648/smoke-gate-$m.log) | /usr/bin/grep -c '^[<>]')
  echo "m648 $m vs develop: $n lines differ ($(/usr/bin/grep -c '^OBS' $S/m648/smoke-gate-$m.log) OBS lines)"; [ "$n" = 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf EXPECT=1 TAG=gate-mc bash $S/m648/smoke/smoke_m648.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m648/smoke-gate-mc.log 2>&1
rc=$?; echo "m648 mc rc=$rc $(tail -n 1 $S/m648/smoke-gate-mc.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
n=$(diff <(/usr/bin/grep '^OBS' $S/m648/smoke-develop.log) <(/usr/bin/grep '^OBS' $S/m648/smoke-gate-mc.log) | /usr/bin/grep -c '^[<>]'); echo "m648 mc vs develop: $n lines differ"; [ "$n" = 0 ] || FAIL=$((FAIL+1))
bash $S/b5/run-gate.sh > $S/m648/run-gate.out 2>&1; rc=$?; echo "b5/run-gate rc=$rc"; cat $S/m648/run-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
bash $S/b5/verify-final-gate.sh > $S/m648/verify-final-gate.out 2>&1; rc=$?; echo "b5/verify-final-gate rc=$rc"; cat $S/m648/verify-final-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "M648_GATE_FAIL=$FAIL"
exit $FAIL
