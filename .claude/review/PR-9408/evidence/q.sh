#!/bin/bash
# q.sh <label> <sql file>: run it on the running server
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
bash $R/up.sh "$1" csql -u dba r9408 -i "$2" 2>&1
