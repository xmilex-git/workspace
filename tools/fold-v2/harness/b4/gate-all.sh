#!/bin/bash
# gate-all.sh <tag>: the B4 gate on both installs, then the memory check on optdebug (B4 smoke, login smoke and the
# thread-entry repro with use_system_malloc=yes in the session conf and glibc's checks on). Exits with the number of
# steps that failed: a nonzero rc of a gate or smoke below, cores the memory check left, a listener left.
t="${1:?tag}"; WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; I=$HOME/optdebug/CUBRID-cas-fold-v2
cd $WS || exit 2
FAIL=0
for m in optdebug release; do
  bash $S/b4/gate-smoke.sh $m $t-$m > $S/b4/gate-$t-$m.out 2>&1; rc=$?; echo "== gate $m rc=$rc"; cut -c1-220 $S/b4/gate-$t-$m.out; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
  TAG=$t-$m bash $S/b4/smoke/repro_entry.sh $HOME/$m/CUBRID-cas-fold-v2 $S/smoke/db foldv2s0 > $S/b4/repro-entry-$t-$m.log 2>&1; rc=$?; echo "repro_entry $m rc=$rc $(/usr/bin/grep -E '^REPRO|^CORE' $S/b4/repro-entry-$t-$m.log | tr '\n' ' ')"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
done
before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
export MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$S/b4/foldv2s0-mc.conf
TAG=$t-mc bash $S/b4/smoke/smoke_b4.sh $I $S/b4/db > $S/b4/gate-$t-mc.log 2>&1; rc=$?; echo "== mc b4 rc=$rc $(/usr/bin/grep -E '^SMOKE' $S/b4/gate-$t-mc.log)"; /usr/bin/grep -E '^CASE [0-9]+ FAIL|^CORES|^ABORT' $S/b4/gate-$t-mc.log | cut -c1-300; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
TAG=$t-mc bash $S/m647/smoke_m647.sh $I $S/smoke/db foldv2s0 > $S/b4/gate-$t-mc-m647.log 2>&1; rc=$?; echo "mc m647 rc=$rc $(/usr/bin/grep -E '^SMOKE|^CORES' $S/b4/gate-$t-mc-m647.log | tr '\n' ' ')"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
TAG=$t-mc bash $S/b4/smoke/repro_entry.sh $I $S/smoke/db foldv2s0 > $S/b4/gate-$t-mc-repro.log 2>&1; rc=$?; echo "mc repro_entry rc=$rc $(/usr/bin/grep -E '^REPRO|^CORE' $S/b4/gate-$t-mc-repro.log | tr '\n' ' ')"; [ $rc -eq 0 ] || FAIL=$((FAIL+1))
after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "mc cores $before -> $after; use_system_malloc lines left in install conf: $(/usr/bin/grep -c use_system_malloc $I/conf/cubrid.conf)"
[ "$after" = "$before" ] || FAIL=$((FAIL+1))
bash /home/cubrid/dev/workspace/tools/fold-v2/harness/listeners.sh '1708|368[0-9][0-9]' | /usr/bin/grep . && { echo "LISTENER LEFT"; FAIL=$((FAIL+1)); }
for m in optdebug release; do echo "$m $(sha256sum $HOME/$m/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5 | cut -c1-12)"; done
echo "B4_GATE_ALL_FAIL=$FAIL"
exit $FAIL
