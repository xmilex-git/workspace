#!/bin/bash
# build-tla.sh [recipe, default incr]: the optdebug build of the instrumented scratch worktree (instrumented.diff
# on the commit under test) into its own install
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r686; W=$HOME/dev/cubrid-worktree/cas-fold-v2-686-tla
cd $WS || exit 2
JOBS=8 INSTALL_PREFIX=$HOME/optdebug/CUBRID-cas-fold-v2-686-tla WORKSPACE=$W just ${1:-incr} optdebug > $S/build-tla.log 2>&1; rc=$?
echo "build tla rc=$rc $(tail -1 $S/build-tla.log | cut -c1-140)"
[ $rc -eq 0 ] || /usr/bin/grep -n -E 'error:' $S/build-tla.log | head -5
echo "fingerprint tla $(sha256sum $HOME/optdebug/CUBRID-cas-fold-v2-686-tla/lib/libcubrid.so.11.5 | cut -c1-12) head $(git -C $W rev-parse --short=10 HEAD) dirty=$(git -C $W status --short | wc -l)"
exit $rc
