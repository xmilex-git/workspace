#!/bin/bash
# rerun-b2b4.sh (after r677's): the chain smokes that call broker_changer or expect SQL_LOG output (b2 case 5, b4 case 10) and the b5 smoke,
# on this session's installs, optdebug, release and under the memory check. Run through chain.sh under gate.lock.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; R=$WS/.git_ignored_dir/scratch/ws-702; P=${PREFIX:?PREFIX}
cd $WS || exit 2
FAIL=0
run() { # tag install env...
  local t=$1 I=$2; shift 2
  /usr/bin/env "$@" TAG=r702-$t bash $S/b2/smoke/smoke_b2.sh $I $S/smoke/db foldv2s0 > $R/rerun-b2-$t.log 2>&1; r=$?
  echo "b2 $t rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b2-$t.log) | $(/usr/bin/grep -E '^CASE 5 ' $R/rerun-b2-$t.log | cut -c1-160)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
  /usr/bin/grep -E '^CASE [0-9]+ FAIL|ABORT|new cores' $R/rerun-b2-$t.log | cut -c1-240
  /usr/bin/env "$@" TAG=r702-$t bash $S/b4/smoke/smoke_b4.sh $I $S/b4/db > $R/rerun-b4-$t.log 2>&1; r=$?
  echo "b4 $t rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b4-$t.log) | $(/usr/bin/grep -E '^CASE 10 ' $R/rerun-b4-$t.log | cut -c1-160)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
  /usr/bin/grep -E '^CASE [0-9]+ FAIL|^CORES|^ABORT' $R/rerun-b4-$t.log | cut -c1-240
  /usr/bin/env "$@" TAG=r702-$t bash $S/b5/smoke/smoke_b5.sh $I $S/smoke/db foldv2s0 > $R/rerun-b5-$t.log 2>&1; r=$?
  echo "b5 $t rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b5-$t.log)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
  /usr/bin/grep -E '^CASE [0-9]+ FAIL|^CORES|^ABORT' $R/rerun-b5-$t.log | cut -c1-240
}
run optdebug $HOME/optdebug/$P X=1
run release $HOME/release/$P X=1
/usr/bin/env MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b2/foldv2s0-mc.conf ENVX="MALLOC_CHECK_=3 MALLOC_PERTURB_=165" TAG=r702-mc bash $S/b2/smoke/smoke_b2.sh $HOME/optdebug/$P $S/smoke/db foldv2s0 > $R/rerun-b2-mc.log 2>&1; r=$?
echo "b2 mc rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b2-mc.log) | $(/usr/bin/grep -E '^CASE 5 ' $R/rerun-b2-mc.log | cut -c1-160)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
/usr/bin/env MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf TAG=r702-mc bash $S/b4/smoke/smoke_b4.sh $HOME/optdebug/$P $S/b4/db > $R/rerun-b4-mc.log 2>&1; r=$?
echo "b4 mc rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b4-mc.log) | $(/usr/bin/grep -E '^CASE 10 ' $R/rerun-b4-mc.log | cut -c1-160)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
/usr/bin/env MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf TAG=r702-mc bash $S/b5/smoke/smoke_b5.sh $HOME/optdebug/$P $S/smoke/db foldv2s0 > $R/rerun-b5-mc.log 2>&1; r=$?
echo "b5 mc rc=$r $(/usr/bin/grep -E '^SMOKE' $R/rerun-b5-mc.log)"; [ $r -eq 0 ] || FAIL=$((FAIL+1))
/usr/bin/grep -E '^CASE [0-9]+ FAIL|^CORES|^ABORT' $R/rerun-b2-mc.log $R/rerun-b4-mc.log $R/rerun-b5-mc.log | cut -c1-240
bash $WS/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | /usr/bin/grep . && { echo "LISTENER LEFT"; FAIL=$((FAIL+1)); }
for m in optdebug release; do echo "$m $(sha256sum $HOME/$m/$P/lib/libcubrid.so.11.5 | cut -c1-12)"; done
echo "R702_B2B4_FAIL=$FAIL"; exit $FAIL
