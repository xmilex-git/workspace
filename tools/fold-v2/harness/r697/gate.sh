#!/bin/bash
# gate.sh: the fold-v2 gate chain and the u3 gate on the installs of the ws-697 worktree (chain.sh), each under the
# harness's lock. The ticket moves the harness into unit_tests/fold; this is the chain run once on its head.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; R=$WS/.git_ignored_dir/scratch/ws-697; H=$WS/tools/fold-v2/harness/r697
cd $WS || exit 2
FAIL=0
echo "head $(git -C $HOME/dev/cubrid-worktree/cas-fold-v2-697 rev-parse --short=10 HEAD) $(date +%F_%T)"
flock $S/gate.lock bash $H/chain.sh > $R/gate-chain.out 2>&1; rc=$?; echo "chain rc=$rc"; tail -n 40 $R/gate-chain.out | cut -c1-300; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
SKIP_CHAIN=1 flock $S/gate.lock bash $H/chain.sh $S/u3/gate.sh > $R/gate-u3.out 2>&1; rc=$?; echo "u3 rc=$rc"; tail -n 8 $R/gate-u3.out | cut -c1-300; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
echo "R697_GATE_FAIL=$FAIL $(date +%F_%T)"
exit $FAIL
