#!/bin/bash
# gate.sh: the gate of map ticket #666 (U0: thin command tools for the lookup utilities) on the two installs already
# built. smoke_u0.sh on optdebug, release and under the memory check; its OBS lines against the same script's run on
# the installs before the move (smoke/base-<mode>.log, cas-fold-v2 8450e07685, fat utilities over libcubridcs): the
# lines that differ must be exactly smoke/expected-diff.txt (each with its reason in the ticket's resolution). Then
# the tool maps no libcubridcs, another OS user is refused (other_user.sh), and the earlier gate chain (m664/gate.sh).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; U=$S/u0
P=${PREFIX:-CUBRID-cas-fold-v2}
cd $WS || exit 2
FAIL=0
sed -e '$a use_system_malloc=yes' $WS/.git_ignored_dir/conf/u0666.conf > $U/u0666-mc.conf
for t in optdebug release mc; do
  case $t in
    mc) MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$U/u0666-mc.conf TAG=gate-mc bash $U/smoke/smoke_u0.sh $HOME/optdebug/$P $U/db u0666 > $U/smoke/gate-mc.log 2>&1; base=optdebug ;;
    *) TAG=gate-$t bash $U/smoke/smoke_u0.sh $HOME/$t/$P $U/db u0666 > $U/smoke/gate-$t.log 2>&1; base=$t ;;
  esac
  rc=$?
  diff <(python3 $U/obs.py $U/smoke/base-$base.log) <(python3 $U/obs.py $U/smoke/gate-$t.log) | /usr/bin/grep '^[<>]' > $U/smoke/gate-$t.diff
  n=$(wc -l < $U/smoke/gate-$t.diff); x=$(diff $U/smoke/expected-diff.txt $U/smoke/gate-$t.diff | /usr/bin/grep -c '^[<>]')
  maps=$(/usr/bin/grep '^INFO maps' $U/smoke/gate-$t.log); cores=$(/usr/bin/grep '^INFO cores' $U/smoke/gate-$t.log)
  echo "u0 $t rc=$rc: $(/usr/bin/grep -c '^OBS' $U/smoke/gate-$t.log) OBS lines, $n differ from the baseline, $x not in expected-diff.txt; $maps; $cores; $(/usr/bin/grep '^INFO fingerprint' $U/smoke/gate-$t.log)"
  [ $rc -eq 0 ] && [ "$x" = 0 ] && [ "$maps" = "INFO maps: libcubridcs=0 libcubridsa=4" ] || FAIL=$((FAIL+1))
  a=${cores##* }; b=${cores#INFO cores: }; b=${b%% *}; [ "$a" = "$b" ] || FAIL=$((FAIL+1))
done
bash $U/smoke/other_user.sh $HOME/optdebug/$P $U/db u0666 > $U/smoke/gate-other-user.log 2>&1
tail -n 3 $U/smoke/gate-other-user.log
/usr/bin/grep -q '^uid 65534: connect refused by the socket file: Permission denied' $U/smoke/gate-other-user.log && /usr/bin/grep -q '^uid 0: adoption frame op 11 reason 7' $U/smoke/gate-other-user.log && /usr/bin/grep -q "^uid $(id -u): connect reply, length 36" $U/smoke/gate-other-user.log || FAIL=$((FAIL+1))
if [ "${SKIP_CHAIN:-0}" = 0 ]; then
  bash $S/m664/gate.sh > $U/regress-gate.out 2>&1; rc=$?; echo "m664/gate rc=$rc"; cat $U/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
fi
echo "listeners left: $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | wc -l)"
echo "U0_GATE_FAIL=$FAIL"
exit $FAIL
