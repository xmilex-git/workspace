#!/bin/bash
# usage: pstat.sh <label> <sqlfile> -> prints instructions:u and csql result line
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
L=$1
export CUBRID=$S/runtime/$L/CUBRID PATH=$S/runtime/$L/CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/runtime/$L/CUBRID/lib CUBRID_DATABASES=$S/db/$L CUBRID_TMP=$S/t/$L
cd $S/db/$L/radb
out=$(perf stat -x, -e instructions:u -o $S/q/pstat.$$ csql -S -u dba -i $2 radb 2>&1)
ins=$(grep instructions $S/q/pstat.$$ | cut -d, -f1); rm -f $S/q/pstat.$$
res=$(echo "$out" | /usr/bin/grep -E '^ +[0-9]+ *$' | tr -s ' \n' ' ')
echo "$L $(basename $2) ins=$ins res=[$res]"
