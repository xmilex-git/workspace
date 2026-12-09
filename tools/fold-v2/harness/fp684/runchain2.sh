#!/bin/bash
# runchain2.sh <tag>: the fastpath smoke (optdebug, release, memory check) and one run of the private gate chain
# from the U2 gate down (u2 -> u1 -> u0 -> m664 -> ...) on the installs CUBRID-fp684 (workspace #684, after the
# rebase onto the U2 head). Run under flock .git_ignored_dir/scratch/fold-v2/gate.lock.
set -u
WS=/home/cubrid/dev/workspace; O=$WS/.git_ignored_dir/scratch/fp684; D=$O/fold-v2; SM=$D/fp684/smoke
tag=$1; R=$O/runs/$tag; mkdir -p $R
echo "start $(date +%T) load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
for m in optdebug release; do sha256sum $HOME/$m/CUBRID-fp684/lib/libcubrid.so.11.5 | cut -c1-12,65- ; done | tee $R/fingerprints.txt
sed -e '$a use_system_malloc=yes' $O/conf/fp684.conf > $R/fp684-mc.conf
for t in optdebug release mc; do
  case $t in
    mc) MALLOC_CHECK_=3 MALLOC_PERTURB_=165 SESSCONF=$R/fp684-mc.conf TAG=$tag-mc bash $SM/smoke_fp684.sh $HOME/optdebug/CUBRID-fp684 > $R/smoke-mc.log 2>&1 ;;
    *) TAG=$tag-$t bash $SM/smoke_fp684.sh $HOME/$t/CUBRID-fp684 > $R/smoke-$t.log 2>&1 ;;
  esac
  rc=$?
  n=$(diff <(/usr/bin/grep '^OBS' $SM/base-optdebug.log) <(/usr/bin/grep '^OBS' $R/smoke-$t.log) | /usr/bin/grep -c '^[<>]')
  echo "fp684 smoke $t rc=$rc: $(/usr/bin/grep -c '^OBS' $R/smoke-$t.log) OBS lines, $n differ from the baseline; $(/usr/bin/grep '^INFO cores' $R/smoke-$t.log)"
done
bash $D/u2/gate.sh > $R/gate-u2.out 2>&1; rc=$?
cp $D/u2/regress-gate.out $R/regress-gate-u1.out; cp $D/u1/regress-gate.out $R/regress-gate.out
echo "end $(date +%T) rc=$rc load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
echo "listeners left:"; ss -ltn | /usr/bin/grep -E ':(1714|374[0-9][0-9])\b'
ps -u $USER -o pid,etime,args | /usr/bin/grep -E 'CUBRID-fp684' | /usr/bin/grep -v grep | cut -c1-150
cat $R/gate-u2.out
