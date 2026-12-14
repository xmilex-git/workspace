#!/bin/bash
# unit-full.sh <mode>...: #722 full unit run (fold and tla labels) of the cas-fold-v2-722 worktree per mode, on the
# lane's 4 port slots (1717-1720 / 21700-22099). Logs in scratch fold-v2/r722.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r722; W=$HOME/dev/cubrid-worktree/cas-fold-v2-722
cd $WS || exit 2
for m in "$@"; do
  JOBS=10 WORKSPACE=$W FOLD_PORT_BASE=1717 FOLD_BROKER_BASE=21700 FOLD_PORT_SLOTS=4 just unit-build $m "FOLD TLA_PATHS" > $S/unit-full-build-$m.log 2>&1
  echo "unit-build $m rc=$? head $(git -C $W rev-parse --short=10 HEAD) dirty=$(git -C $W status --porcelain -uno | wc -l)"
  WORKSPACE=$W just unit-test $m -L '^[ft][ol][la]d?$' > $S/unit-full-$m.log 2>&1
  echo "unit-test $m rc=$? $(/usr/bin/grep -E 'tests passed' $S/unit-full-$m.log)"
  /usr/bin/grep -E '\((Failed|Timeout|Not Run)\)' $S/unit-full-$m.log | head -20
done
