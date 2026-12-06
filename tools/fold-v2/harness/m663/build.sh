#!/bin/bash
# build.sh: both builds of cas-fold-v2 with the CI toolchain, one after the other, then the fingerprints (map ticket #663).
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; W=$HOME/dev/cubrid-worktree/cas-fold-v2
cd $WS || exit 2
rc_all=0
for m in optdebug release; do
  JOBS=${JOBS:-8} WORKSPACE=$W just incr $m > $S/m663/build-$m.log 2>&1; rc=$?
  echo "build $m rc=$rc $(tail -1 $S/m663/build-$m.log | cut -c1-140)"
  [ $rc -eq 0 ] || rc_all=1
  echo "fingerprint $m $(sha256sum $HOME/$m/CUBRID-cas-fold-v2/lib/libcubrid.so.11.5 | cut -c1-12) head $(git -C $W rev-parse --short=10 HEAD)"
done
exit $rc_all
