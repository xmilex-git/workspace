#!/bin/bash
# base.sh: the baseline of map ticket #669 (U3): smoke_u3.sh on the installs before the move (cas-fold-v2
# 8fe013239b, kept by mkbase.sh as <mode>/CUBRID-cas-fold-v2-u3base). Run again whenever smoke_u3.sh changes.
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u3
for t in ${MODES:-optdebug release}; do
  TAG=base-$t bash $U/smoke/smoke_u3.sh $HOME/$t/CUBRID-cas-fold-v2-u3base > $U/smoke/base-$t.log 2>&1
  echo "base $t rc=$? $(/usr/bin/grep -c '^OBS' $U/smoke/base-$t.log) OBS lines; $(/usr/bin/grep '^INFO cores' $U/smoke/base-$t.log)"
done
