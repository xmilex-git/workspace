#!/bin/bash
# base.sh: the baselines of map ticket #668 (U2): smoke_u2.sh on the installs before the move (cas-fold-v2
# 218feba273, kept by mkbase.sh as <mode>/CUBRID-cas-fold-v2-u2base). Run again whenever smoke_u2.sh changes.
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u2
for t in optdebug release; do
  TAG=base-$t bash $U/smoke/smoke_u2.sh $HOME/$t/CUBRID-cas-fold-v2-u2base > $U/smoke/base-$t.log 2>&1
  echo "base $t rc=$? $(/usr/bin/grep -c '^OBS' $U/smoke/base-$t.log) OBS lines; $(/usr/bin/grep '^INFO cores' $U/smoke/base-$t.log)"
done
