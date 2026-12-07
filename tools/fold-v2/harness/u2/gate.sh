#!/bin/bash
# gate.sh: the gate of map ticket #668 (U2: thin command tools for compactdb, loaddb and unloaddb) on the two
# installs already built. smoke_u2.sh on optdebug, release and under the memory check; its OBS lines against the
# same script's run on the installs before the move (smoke/base-<mode>.log, made by base.sh from cas-fold-v2
# 218feba273): the lines that differ must be exactly smoke/expected-diff-<mode>.txt (each with its reason in the
# ticket's resolution). Then every tool the smoke looked at maps no libcubridcs, no new core, and the earlier gate
# chain (u1/gate.sh, which runs u0/gate.sh and m664/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; U=$S/u2	# a copy of tools/fold-v2/harness/u2 is run from there
P=${PREFIX:-CUBRID-cas-fold-v2}
cd $WS || exit 2
FAIL=0
sed -e '$a use_system_malloc=yes' $WS/.git_ignored_dir/conf/u2668.conf > $U/u2668-mc.conf
for t in optdebug release mc; do
  case $t in
    mc) MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$U/u2668-mc.conf TAG=gate-mc bash $U/smoke/smoke_u2.sh $HOME/optdebug/$P > $U/smoke/gate-mc.log 2>&1; base=optdebug ;;
    *) TAG=gate-$t bash $U/smoke/smoke_u2.sh $HOME/$t/$P > $U/smoke/gate-$t.log 2>&1; base=$t ;;
  esac
  rc=$?
  diff <(python3 $U/obs.py $U/smoke/base-$base.log) <(python3 $U/obs.py $U/smoke/gate-$t.log) | /usr/bin/grep '^[<>]' > $U/smoke/gate-$t.diff
  n=$(wc -l < $U/smoke/gate-$t.diff); x=$(diff $U/smoke/expected-diff-$base.txt $U/smoke/gate-$t.diff | /usr/bin/grep -c '^[<>]')
  badmaps=$(/usr/bin/grep '^INFO maps' $U/smoke/gate-$t.log | /usr/bin/grep -c -v 'libcubridcs=0 libcubridsa=4$'); nmaps=$(/usr/bin/grep -c '^INFO maps' $U/smoke/gate-$t.log)
  cores=$(/usr/bin/grep '^INFO cores' $U/smoke/gate-$t.log)
  echo "u2 $t rc=$rc: $(/usr/bin/grep -c '^OBS' $U/smoke/gate-$t.log) OBS lines, $n differ from the baseline, $x not in expected-diff-$base.txt; tools mapped $nmaps, with libcubridcs or without libcubridsa $badmaps; $cores; $(/usr/bin/grep '^INFO fingerprint' $U/smoke/gate-$t.log)"
  [ $rc -eq 0 ] && [ "$x" = 0 ] && [ "$nmaps" -gt 0 ] && [ "$badmaps" = 0 ] || FAIL=$((FAIL+1))
  a=${cores##* }; b=${cores#INFO cores: }; b=${b%% *}; [ -n "$cores" ] && [ "$a" = "$b" ] || FAIL=$((FAIL+1))
done
if [ "${SKIP_CHAIN:-0}" = 0 ]; then
  bash $S/u1/gate.sh > $U/regress-gate.out 2>&1; rc=$?; echo "u1/gate rc=$rc"; tail -n 14 $U/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
fi
echo "listeners left: $(ss -ltn | /usr/bin/grep -c -E ':(1708|368[0-9][0-9])\b')"
echo "U2_GATE_FAIL=$FAIL"
exit $FAIL
