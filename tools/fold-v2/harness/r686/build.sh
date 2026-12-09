#!/bin/bash
# build.sh [recipe, default incr]: both builds of the #686 worktree into its own installs, then the fingerprints
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r686; W=$HOME/dev/cubrid-worktree/cas-fold-v2-686
R=${1:-incr}
cd $WS || exit 2
rc_all=0
for m in optdebug release; do
  JOBS=8 INSTALL_PREFIX=$HOME/$m/CUBRID-cas-fold-v2-686 WORKSPACE=$W just $R $m > $S/build-$m.log 2>&1; rc=$?
  echo "build $m rc=$rc $(tail -1 $S/build-$m.log | cut -c1-140)"
  [ $rc -eq 0 ] || { rc_all=1; /usr/bin/grep -n -E 'error:' $S/build-$m.log | head -5; }
  echo "fingerprint $m $(sha256sum $HOME/$m/CUBRID-cas-fold-v2-686/lib/libcubrid.so.11.5 | cut -c1-12) head $(git -C $W rev-parse --short=10 HEAD) dirty=$(git -C $W status --short | wc -l)"
done
exit $rc_all
