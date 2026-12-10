#!/bin/bash
# gate.sh: the gate of map ticket #677 on the head of the ws-677 worktree: incremental builds of both modes, the
# ticket's smoke on optdebug, release and under the memory check, then the fold-v2 gate chain and the u3 gate on
# this session's installs (chain.sh), under the harness's lock.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; R=$S/r677
cd $WS || exit 2
FAIL=0
bash $R/incr.sh optdebug release > $R/gate-incr.out 2>&1 || FAIL=$((FAIL+1))
cat $R/gate-incr.out
echo "head $(git -C /home/cubrid/dev/cubrid-worktree/cas-fold-v2-677 rev-parse --short=10 HEAD)"
for t in optdebug release mc; do
  case $t in
    mc) SESSCONF=$R/r677-mc.conf ENVX="MALLOC_CHECK_=3 MALLOC_PERTURB_=165" TAG=gate-mc bash $R/smoke/smoke_r677.sh $HOME/optdebug/CUBRID-cas-fold-v2-677 > $R/smoke/gate-mc.log 2>&1 ;;
    *) TAG=gate-$t bash $R/smoke/smoke_r677.sh $HOME/$t/CUBRID-cas-fold-v2-677 > $R/smoke/gate-$t.log 2>&1 ;;
  esac
  rc=$?
  echo "r677 $t rc=$rc: $(/usr/bin/grep -E '^SMOKE|^install' $R/smoke/gate-$t.log | tr '\n' ' ')"
  /usr/bin/grep -E '^CASE [0-9] FAIL|ABORT|LISTENER' $R/smoke/gate-$t.log | cut -c1-240
  [ $rc -eq 0 ] || FAIL=$((FAIL+1))
done
echo "R677_SMOKE_FAIL=$FAIL"
if [ "${SKIP_CHAIN:-0}" = 0 ]; then
  flock $S/gate.lock bash $R/chain.sh > $R/gate-chain.out 2>&1; rc=$?; echo "chain rc=$rc"; tail -n 40 $R/gate-chain.out | cut -c1-300; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
  SKIP_CHAIN=1 flock $S/gate.lock bash $R/chain.sh $S/u3/gate.sh > $R/gate-u3.out 2>&1; rc=$?; echo "u3 rc=$rc"; tail -n 8 $R/gate-u3.out | cut -c1-300; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
fi
echo "R677_GATE_FAIL=$FAIL"
exit $FAIL
