#!/bin/bash
# gate.sh: the gate of map ticket #693 (loaddb and unloaddb of db@host use the files of the tool's host) on the
# two installs already built. smoke_r693.sh on optdebug, release and under the memory check; its OBS lines against
# the same script's run on develop's installs (smoke/base-<mode>.log, made by base.sh): the lines that differ must
# be exactly expected-diff-<mode>.txt (each with its reason in the ticket's resolution), and its FOLD lines (what
# the tool refuses, what a hand-made client gets) must be exactly expected-fold.txt. No new core. Then the gate of
# the local tools (u2/gate.sh, which runs the earlier chain): a local run is not changed by this ticket.
# Run under: flock .git_ignored_dir/scratch/fold-v2/gate.lock bash tools/fold-v2/harness/r693/gate.sh
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; R=$S/r693; H=$WS/tools/fold-v2/harness/r693
P=${PREFIX:-CUBRID-cas-fold-v2}
cd $WS || exit 2
FAIL=0
sed -e '$a use_system_malloc=yes' $WS/.git_ignored_dir/conf/r693.conf > $R/r693-mc.conf
# obs <log>: the OBS lines two runs are compared by. Dropped: the load worker's own interrupt line, which comes or
# not by the moment (as in u2/obs.py), and the count of every hash file in /tmp, which other runs' files change
# (ul51 counts the ones its own kill left)
obs() { /usr/bin/grep '^OBS' "$1" | /usr/bin/grep -v -x -e 'OBS ld50 err: Line N:Has been interrupted.' -e 'OBS x scratch files: [0-9]*'; }
# VERDICT=1: no run, the verdict of the logs of the last one (after an expected-diff file was written)
for t in optdebug release mc; do
  base=$t; [ $t = mc ] && base=optdebug
  if [ "${VERDICT:-0}" = 0 ]; then
    if [ $t = mc ]; then
      MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$R/r693-mc.conf TAG=gate-mc bash $H/smoke_r693.sh $HOME/optdebug/$P > $R/smoke/gate-mc.log 2>&1
    else
      TAG=gate-$t bash $H/smoke_r693.sh $HOME/$t/$P > $R/smoke/gate-$t.log 2>&1
    fi
  fi
  diff <(obs $R/smoke/base-$base.log) <(obs $R/smoke/gate-$t.log) | /usr/bin/grep '^[<>]' > $R/smoke/gate-$t.diff
  n=$(wc -l < $R/smoke/gate-$t.diff); x=$(diff $H/expected-diff-$base.txt $R/smoke/gate-$t.diff | /usr/bin/grep -c '^[<>]')
  /usr/bin/grep '^FOLD' $R/smoke/gate-$t.log > $R/smoke/gate-$t.fold; f=$(diff $H/expected-fold.txt $R/smoke/gate-$t.fold | /usr/bin/grep -c '^[<>]')
  cores=$(/usr/bin/grep '^INFO cores' $R/smoke/gate-$t.log)
  echo "r693 $t: $(obs $R/smoke/gate-$t.log | wc -l) OBS lines, $n differ from develop's, $x not in expected-diff-$base.txt; $(wc -l < $R/smoke/gate-$t.fold) FOLD lines, $f not as expected-fold.txt; $cores; $(/usr/bin/grep '^INFO fingerprint' $R/smoke/gate-$t.log)"
  [ "$x" = 0 ] && [ "$f" = 0 ] && [ "$(/usr/bin/grep -c ABORT $R/smoke/gate-$t.log)" = 0 ] || FAIL=$((FAIL+1))
  a=${cores##* }; b=${cores#INFO cores: }; b=${b%% *}; [ -n "$cores" ] && [ "$a" = "$b" ] || FAIL=$((FAIL+1))
done
if [ "${SKIP_CHAIN:-0}" = 0 ] && [ "${VERDICT:-0}" = 0 ]; then
  bash $S/u2/gate.sh > $R/regress-gate.out 2>&1; rc=$?; echo "u2/gate rc=$rc"; tail -n 20 $R/regress-gate.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
fi
echo "listeners left: $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1700|1708|360[0-9][0-9]|368[0-9][0-9]' | wc -l)"
echo "R693_GATE_FAIL=$FAIL"
exit $FAIL
