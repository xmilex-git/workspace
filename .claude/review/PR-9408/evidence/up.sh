#!/bin/bash
# up.sh <label> <command...>: run a command with the environment of one install
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
export CUBRID=$R/runtime/$1/CUBRID; shift
export CUBRID_DATABASES=$R/db PATH=$CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
export CUBRID_TMP=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408/s CUBRID_MSG_LANG=en_US CUBRID_LANG=en_US.utf8
mkdir -p "$R/db" "$CUBRID_TMP"; cd "$R/db" || exit 1
"$@"
