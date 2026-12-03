#!/bin/bash
# gate.sh: the gate of map ticket #650 on the two installs already built: the altHosts smoke on optdebug, release
# and under the memory check (their OBS lines must be the same), then the earlier stages' gate (m648/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
cd $WS || exit 2
FAIL=0
for m in optdebug release; do
  EXPECT=1 TAG=gate-$m bash $S/m650/smoke/smoke_m650.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m650/smoke-gate-$m.log 2>&1
  rc=$?; echo "m650 $m rc=$rc $(/usr/bin/grep -E '^PASS=' $S/m650/smoke-gate-$m.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf EXPECT=1 TAG=gate-mc bash $S/m650/smoke/smoke_m650.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m650/smoke-gate-mc.log 2>&1
rc=$?; echo "m650 mc rc=$rc $(/usr/bin/grep -E '^PASS=' $S/m650/smoke-gate-mc.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
for o in release mc; do
  n=$(diff <(/usr/bin/grep '^OBS' $S/m650/smoke-gate-optdebug.log) <(/usr/bin/grep '^OBS' $S/m650/smoke-gate-$o.log) | /usr/bin/grep -c '^[<>]')
  echo "m650 optdebug vs $o: $n lines differ"; [ "$n" = 0 ] || FAIL=$((FAIL+1))
done
bash $S/m648/gate.sh > $S/m650/regress-gate.out 2>&1; rc=$?; echo "m648/gate rc=$rc"; cat $S/m650/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "M650_GATE_FAIL=$FAIL"
exit $FAIL
