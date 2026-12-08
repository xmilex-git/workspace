#!/bin/bash
# gate.sh: the gate of map ticket #669 (U3: the log receiver and the log applier are HA thread groups of the
# server, applyinfo a thin command tool) on the two installs already built. smoke/smoke_u3.sh on optdebug, release
# and under the memory check; its OBS lines against the same script's run on the installs before the move
# (smoke/base-<mode>.log, made by base.sh from cas-fold-v2 8fe013239b): the lines that differ must be exactly
# smoke/expected-diff-<mode>.txt (each with its reason in the ticket's resolution). Then no process of a node maps
# libcubridcs, no daemon process is left, no core and no assert, and the earlier gate chain (u2/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; U=$S/u3
P=${PREFIX:-CUBRID-cas-fold-v2}
cd $WS || exit 2
FAIL=0
for t in ${LANES:-optdebug release mc}; do
  case $t in
    mc) ENVV="-e MALLOC_CHECK_=3 -e MALLOC_PERTURB_=165" EXTRA_CONF="use_system_malloc=yes" TAG=gate-mc bash $U/smoke/smoke_u3.sh $HOME/optdebug/$P > $U/smoke/gate-mc.log 2>&1; base=optdebug ;;
    *) TAG=gate-$t bash $U/smoke/smoke_u3.sh $HOME/$t/$P > $U/smoke/gate-$t.log 2>&1; base=$t ;;
  esac
  rc=$?
  diff <(/usr/bin/grep '^OBS' $U/smoke/base-$base.log) <(/usr/bin/grep '^OBS' $U/smoke/gate-$t.log) | /usr/bin/grep '^[<>]' > $U/smoke/gate-$t.diff
  n=$(wc -l < $U/smoke/gate-$t.diff); x=$(diff $U/smoke/expected-diff-$base.txt $U/smoke/gate-$t.diff | /usr/bin/grep -c '^[<>]')
  nmaps=$(/usr/bin/grep -c '^INFO maps' $U/smoke/gate-$t.log); badmaps=$(/usr/bin/grep '^INFO maps' $U/smoke/gate-$t.log | /usr/bin/grep -c -v 'libcubridcs=0$')
  daemons=$(/usr/bin/grep '^INFO daemons' $U/smoke/gate-$t.log | /usr/bin/grep -c -v ': 0$')
  cores=$(/usr/bin/grep '^INFO cores' $U/smoke/gate-$t.log); asserts=$(/usr/bin/grep '^INFO asserts' $U/smoke/gate-$t.log)
  echo "u3 $t rc=$rc: $(/usr/bin/grep -c '^OBS' $U/smoke/gate-$t.log) OBS lines, $n differ from the baseline, $x not in expected-diff-$base.txt; maps lines $nmaps, with libcubridcs $badmaps; nodes with a daemon process $daemons; $cores; $asserts; $(/usr/bin/grep '^INFO install' $U/smoke/gate-$t.log)"
  if [ $t = mc ]; then /usr/bin/grep -q '^INFO malloc env of the servers: n1 2 n2 2, use_system_malloc lines in cubrid.conf 1$' $U/smoke/gate-mc.log || { echo "mc lane: the servers did not run under the memory check"; FAIL=$((FAIL+1)); }; fi
  [ $rc -eq 0 ] && [ "$x" = 0 ] && [ "$nmaps" -gt 0 ] && [ "$badmaps" = 0 ] && [ "$daemons" = 0 ] && [ "$cores" = "INFO cores: 0" ] && [ "$asserts" = "INFO asserts: 0" ] || FAIL=$((FAIL+1))
done
if [ "${SKIP_CHAIN:-0}" = 0 ]; then
  bash $S/u2/gate.sh > $U/regress-gate.out 2>&1; rc=$?; echo "u2/gate rc=$rc"; tail -n 16 $U/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
fi
echo "U3_GATE_FAIL=$FAIL"
exit $FAIL
