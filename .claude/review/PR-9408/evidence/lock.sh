#!/bin/bash
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
bash $R/up.sh $1 csql -u dba --no-auto-commit r9408 -i $R/a.sql > $R/lock.$1.a.out 2>&1 &
sleep 3; echo "-- $1 B"; bash $R/up.sh $1 csql -u dba r9408 -i $R/b2.sql 2>&1 | /usr/bin/grep -E '^ +[0-9]+|row|ERROR|control'; wait
