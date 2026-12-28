#!/bin/bash
# q.sh <label> <db> <sqlfile> [csql opts]
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471
L=$1; DB=$2; F=$3; shift 3
I=$S/rt/$L/CUBRID
export CUBRID=$I PATH=$I/bin:$PATH LD_LIBRARY_PATH=$I/lib CUBRID_DATABASES=$S/db/$L CUBRID_TMP=$S/t/$L CUBRID_CHARSET=en_US.utf8
cd $S/db/$L && timeout 60 csql -u dba $DB -i $F "$@" 2>&1
