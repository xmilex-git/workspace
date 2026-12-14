#!/bin/bash
# relbuild.sh <commit>...: for each commit, check the cas-fold-v2-722 worktree out at it (detached), build release
# incrementally into the worktree's prefix, and copy that prefix to scratch meas/inst-fold-<commit> as a real install:
# every ELF under bin/ lib/ cci/lib/ gets RPATH <copy>/lib (cubrid-build P4: a cp -a copy otherwise loads the prefix's
# current libraries, whatever was built there last). The worktree goes back to wip/722 and is built again at the end.
set -u
WS=/home/cubrid/dev/workspace; M=$WS/.git_ignored_dir/scratch/fold-v2/r722/meas; W=$HOME/dev/cubrid-worktree/cas-fold-v2-722
P=$HOME/release/CUBRID-cas-fold-v2-722
cd $WS || exit 2
[ -z "$(git -C $W status --porcelain -uno)" ] || { echo "ABORT: worktree dirty"; exit 2; }
for c in "$@"; do
  c=$(git -C $W rev-parse --short=10 "$c") || exit 2; C=$M/inst-fold-$c
  [ -e "$C" ] && { echo "ABORT: $C exists"; exit 2; }
  git -C $W checkout -q --detach "$c" || exit 2
  WORKSPACE=$W just incr release > $M/../relbuild-$c.log 2>&1; rc=$?
  echo "BUILD $c rc=$rc $(/usr/bin/grep -E '^installed' $M/../relbuild-$c.log | tail -1)"
  [ $rc = 0 ] || { git -C $W checkout -q wip/722; exit 2; }
  cp -a $P $C || exit 2
  n=0
  for f in $(find $C/bin $C/lib $C/cci/lib -type f 2> /dev/null); do
    readelf -d "$f" 2> /dev/null | /usr/bin/grep -q '(RPATH)' || continue
    patchelf --remove-rpath "$f" && patchelf --force-rpath --set-rpath $C/lib "$f" && n=$((n + 1))
  done
  echo "COPY $c patched=$n ldd_libcubrid=$(LD_LIBRARY_PATH= ldd $C/bin/cub_server | /usr/bin/grep -oE '=> [^ ]*libcubrid\.so[^ ]*' | cut -c4-) md5=$(md5sum $C/lib/libcubrid.so.11.5 | cut -c1-12)"
done
git -C $W checkout -q wip/722 || exit 2
WORKSPACE=$W just incr release > $M/../relbuild-wip.log 2>&1
echo "BUILD wip/722 $(git -C $W rev-parse --short=10 HEAD) rc=$? md5=$(md5sum $P/lib/libcubrid.so.11.5 | cut -c1-12)"
