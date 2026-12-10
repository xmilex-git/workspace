#!/bin/bash
# build.sh: optdebug then release of the ws-677 worktree into its own prefixes, one after the other (cubrid-build P11)
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r677; W=/home/cubrid/dev/cubrid-worktree/cas-fold-v2-677
cd $WS || exit 2
rc=0
for m in optdebug release; do
  JOBS=8 INSTALL_PREFIX=/home/cubrid/$m/CUBRID-cas-fold-v2-677 WORKSPACE=$W just build $m > $S/build-$m.log 2>&1 || rc=1
  tail -n 1 $S/build-$m.log
  sha256sum /home/cubrid/$m/CUBRID-cas-fold-v2-677/lib/libcubrid.so.11.5
done
exit $rc
