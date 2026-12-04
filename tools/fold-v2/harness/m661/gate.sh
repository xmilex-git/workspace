#!/bin/bash
# gate.sh: the gate of map ticket #661 (a cancel between the requests of an open upload, an idle session accepts a
# cancel) on the two installs already built: the cancel probe on optdebug and under the memory check (release has no
# echo stream kind) with its OBS lines diffed against the develop CAS run (m661/probe-develop.log, develop answers an
# accepted cancel with 9000), then the earlier gate chain (m659/gate.sh, stream smoke with case 5).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
cd $WS || exit 2
FAIL=0
bash $S/m661/probe_cancel.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 gate-optdebug > $S/m661/probe-gate-optdebug.log 2>&1
MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/stream/stream-mc.conf bash $S/m661/probe_cancel.sh $HOME/optdebug/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 gate-mc > $S/m661/probe-gate-mc.log 2>&1
for t in optdebug mc; do
  n=$(diff <(/usr/bin/grep '^OBS' $S/m661/probe-develop.log | sed 's/qc=9000/qc=0/') <(/usr/bin/grep '^OBS' $S/m661/probe-gate-$t.log) | /usr/bin/grep -c '^[<>]')
  echo "m661 probe $t: $(/usr/bin/grep -c '^OBS' $S/m661/probe-gate-$t.log) OBS lines, $n differ from develop CAS; $(/usr/bin/grep '^CORES' $S/m661/probe-gate-$t.log)"
  [ "$n" = 0 ] && [ "$(/usr/bin/grep -c '^OBS' $S/m661/probe-gate-$t.log)" = 10 ] || FAIL=$((FAIL+1))
  /usr/bin/grep '^CORES' $S/m661/probe-gate-$t.log | awk '{exit !($2 == $4)}' || FAIL=$((FAIL+1))
done
bash $S/m659/gate.sh > $S/m661/regress-gate.out 2>&1; rc=$?; echo "m659/gate rc=$rc"; cat $S/m661/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "M661_GATE_FAIL=$FAIL"
exit $FAIL
