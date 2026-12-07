#!/bin/bash
# base.sh: the baselines of map ticket #667 (U1): smoke_u1.sh on the installs before the move (cas-fold-v2
# a8d042d57f, kept by mkbase.sh as <mode>/CUBRID-cas-fold-v2-u1base). Run again whenever smoke_u1.sh changes.
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u1
for t in optdebug release; do
  TAG=base-$t bash $U/smoke/smoke_u1.sh $HOME/$t/CUBRID-cas-fold-v2-u1base > $U/smoke/base-$t.log 2>&1
  echo "base $t rc=$? $(/usr/bin/grep -c '^OBS' $U/smoke/base-$t.log) OBS lines; $(/usr/bin/grep '^INFO cores' $U/smoke/base-$t.log)"
done
