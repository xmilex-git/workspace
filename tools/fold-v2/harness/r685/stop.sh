#!/bin/bash
# stop.sh <copy name>
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
case $1 in /*) INST=$1; TAG=$(basename $(dirname $1))-$(basename $1);; *) INST=$R685/$1; TAG=$1;; esac
. $R685/env.sh "$INST"
bash $CTL stop $DB > $R685/$TAG.stop.out 2>&1
/usr/bin/grep -E '^(RESULT|MASTER)' $R685/$TAG.stop.out
