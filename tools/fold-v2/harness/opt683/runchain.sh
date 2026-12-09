#!/bin/bash
# runchain.sh <head|base> <tag>: one run of the private gate chain (u1 -> u0 -> m664 -> ...) on the opt683 installs
# (head) or on the fold-before installs CUBRID-opt683-base (base: the harness scripts are switched in place and
# switched back). Run under flock .git_ignored_dir/scratch/fold-v2/gate.lock.
set -u
WS=/home/cubrid/dev/workspace; O=$WS/.git_ignored_dir/scratch/opt683; D=$O/fold-v2
side=$1; tag=$2; R=$O/runs/$tag-$side; mkdir -p $R
mapfile -t F < <(find $D -type f \( -name '*.sh' -o -name '*.py' \) -not -path '*/out-*' | xargs /usr/bin/grep -lE 'CUBRID-opt683' )
sw() { # $1 = to-base | to-head
  if [ $1 = to-base ]; then sed -i -E 's#CUBRID-opt683\b#CUBRID-opt683-base#g' "${F[@]}"; else sed -i -E 's#CUBRID-opt683-base#CUBRID-opt683#g' "${F[@]}"; fi
}
nbase() { cat "${F[@]}" | /usr/bin/grep -c 'CUBRID-opt683-base'; }
[ "$(nbase)" = 0 ] || { echo "harness already switched"; exit 2; }
echo "start $(date +%T) side=$side load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
if [ $side = base ]; then
  sw to-base; echo "switched: $(nbase) lines"
  for m in optdebug release; do cmp -s $HOME/$m/CUBRID-opt683/conf/cubrid.conf $HOME/$m/CUBRID-opt683-base/conf/cubrid.conf || echo "conf differs: $m"; done
  PREFIX=CUBRID-opt683-base bash $D/u1/gate.sh > $R/gate-u1.out 2>&1; rc=$?
  sw to-head; echo "switched back: $(nbase) lines"
else
  bash $D/u1/gate.sh > $R/gate-u1.out 2>&1; rc=$?
fi
cp $D/u1/regress-gate.out $R/regress-gate.out
for m in optdebug release; do sha256sum $HOME/$m/CUBRID-opt683${side/head/}*/lib/libcubrid.so.11.5 2>/dev/null | cut -c1-12,65- ; done > $R/fingerprints.txt
echo "end $(date +%T) rc=$rc load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
echo "listeners left:"; ss -ltn | /usr/bin/grep -E ':(1714|374[0-9][0-9])\b' | /usr/bin/grep -v ':37415 '
ps -u $USER -o pid,etime,args | /usr/bin/grep -E 'CUBRID-opt683' | /usr/bin/grep -v grep | cut -c1-150
cat $R/gate-u1.out
