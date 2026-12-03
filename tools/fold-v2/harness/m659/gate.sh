#!/bin/bash
# gate.sh: the gate of map ticket #659 (develop merge 81da1ce21e) on the two installs already built: the merge smoke
# on optdebug, release and under the memory check, the stream smoke on the same three (SKIP_CASE5=1: the cancel
# case predates B5's rule, workspace #661), then the earlier stages' gate (m650/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
cd $WS || exit 2
FAIL=0
for m in optdebug release; do
  TAG=gate-$m bash $S/m659/smoke/smoke_m659.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m659/smoke-gate-$m.log 2>&1
  rc=$?; echo "m659 $m rc=$rc $(tail -n 1 $S/m659/smoke-gate-$m.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
  SKIP_CASE5=1 bash $S/stream/smoke_stream.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 $m m659-gate-$m > $S/m659/stream-gate-$m.log 2>&1
  rc=$?; echo "stream $m rc=$rc $(tail -n 1 $S/m659/stream-gate-$m.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
done
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf TAG=gate-mc bash $S/m659/smoke/smoke_m659.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/m659/smoke-gate-mc.log 2>&1
rc=$?; echo "m659 mc rc=$rc $(tail -n 1 $S/m659/smoke-gate-mc.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/stream/stream-mc.conf SKIP_CASE5=1 bash $S/stream/smoke_stream.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 optdebug m659-gate-mc > $S/m659/stream-gate-mc.log 2>&1
rc=$?; echo "stream mc rc=$rc $(tail -n 1 $S/m659/stream-gate-mc.log)"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
for o in release mc; do
  n=$(diff <(/usr/bin/grep '^OBS' $S/m659/smoke-gate-optdebug.log | sed -E 's/\([0-9.]+ sec\)//g') <(/usr/bin/grep '^OBS' $S/m659/smoke-gate-$o.log | sed -E 's/\([0-9.]+ sec\)//g') | /usr/bin/grep -c '^[<>]')
  echo "m659 optdebug vs $o: $n lines differ"; [ "$n" = 0 ] || FAIL=$((FAIL+1))
done
bash $S/m650/gate.sh > $S/m659/regress-gate.out 2>&1; rc=$?; echo "m650/gate rc=$rc"; cat $S/m659/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "M659_GATE_FAIL=$FAIL"
exit $FAIL
