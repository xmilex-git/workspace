#!/bin/bash
# build.sh <mode>...: #722 fresh builds of the cas-fold-v2-722 worktree with the CI toolchain into
# ~/<mode>/CUBRID-cas-fold-v2-722, then the libcubrid fingerprint. Logs in scratch fold-v2/r722.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r722; W=$HOME/dev/cubrid-worktree/cas-fold-v2-722
cd $WS || exit 2
rc_all=0
for m in "$@"; do
  INSTALL_PREFIX=$HOME/$m/CUBRID-cas-fold-v2-722 JOBS=${JOBS:-16} WORKSPACE=$W just build $m > $S/build-$m.log 2>&1; rc=$?
  echo "build $m rc=$rc $(tail -1 $S/build-$m.log | cut -c1-140)"
  [ $rc -eq 0 ] || rc_all=1
  echo "fingerprint $m $(sha256sum $HOME/$m/CUBRID-cas-fold-v2-722/lib/libcubrid.so.11.5 | cut -c1-12) head $(git -C $W rev-parse --short=10 HEAD) dirty=$(git -C $W status --porcelain -uno | wc -l)"
done
exit $rc_all
