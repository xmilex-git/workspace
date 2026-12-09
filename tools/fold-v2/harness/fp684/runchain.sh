#!/bin/bash
# runchain.sh <tag>: one run of the private gate chain (u1 -> u0 -> m664 -> ...) on the installs CUBRID-fp684
# (workspace #684). Run under flock .git_ignored_dir/scratch/fold-v2/gate.lock.
set -u
WS=/home/cubrid/dev/workspace; O=$WS/.git_ignored_dir/scratch/fp684; D=$O/fold-v2
tag=$1; R=$O/runs/$tag; mkdir -p $R
echo "start $(date +%T) load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
bash $D/u1/gate.sh > $R/gate-u1.out 2>&1; rc=$?
cp $D/u1/regress-gate.out $R/regress-gate.out
for m in optdebug release; do sha256sum $HOME/$m/CUBRID-fp684/lib/libcubrid.so.11.5 | cut -c1-12,65- ; done > $R/fingerprints.txt
echo "end $(date +%T) rc=$rc load=$(cut -d' ' -f1-3 /proc/loadavg) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
echo "listeners left:"; ss -ltn | /usr/bin/grep -E ':(1714|374[0-9][0-9])\b' | /usr/bin/grep -v ':37415 '
ps -u $USER -o pid,etime,args | /usr/bin/grep -E 'CUBRID-fp684' | /usr/bin/grep -v grep | cut -c1-150
cat $R/gate-u1.out
