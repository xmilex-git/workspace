#!/bin/bash
# incr.sh [mode...]: incremental build of the ws-677 worktree into its own prefixes, one mode after the other
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r677; W=/home/cubrid/dev/cubrid-worktree/cas-fold-v2-677
cd $WS || exit 2
rc=0
for m in "${@:-optdebug}"; do
  JOBS=8 WORKSPACE=$W just incr $m > $S/incr-$m.log 2>&1 || rc=1
  tail -n 1 $S/incr-$m.log
  /usr/bin/grep -E 'error:|Error [0-9]' $S/incr-$m.log | head -20
  sha256sum /home/cubrid/$m/CUBRID-cas-fold-v2-677/lib/libcubrid.so.11.5
done
exit $rc
