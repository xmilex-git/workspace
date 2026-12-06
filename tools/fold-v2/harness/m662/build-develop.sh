#!/bin/bash
# build-develop.sh: the merged develop commit (19d436cc48) built the same way, for the CTP baseline (optdebug) and YCSB (release).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; W=$HOME/dev/cubrid-worktree/develop-19d436cc48
cd $WS || exit 2
rc_all=0
for m in optdebug release; do
  JOBS=${JOBS:-8} INSTALL_PREFIX=$HOME/$m/CUBRID-develop-19d436cc48 WORKSPACE=$W just build $m > $S/m662/build-develop-$m.log 2>&1; rc=$?
  echo "build develop $m rc=$rc $(tail -1 $S/m662/build-develop-$m.log | cut -c1-140)"
  [ $rc -eq 0 ] || rc_all=1
  echo "fingerprint develop $m $(sha256sum $HOME/$m/CUBRID-develop-19d436cc48/lib/libcubrid.so.11.5 | cut -c1-12)"
done
exit $rc_all
