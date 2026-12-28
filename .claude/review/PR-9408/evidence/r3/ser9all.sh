#!/bin/bash
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
for x in "dev-debug a" "head-debug b" "dev-release c" "head-release d"; do bash $R/ser9.sh $x > $R/ser9.${x%% *}.log 2>&1 & done; wait; cat $R/ser9.*.log
cd $R/out9; for p in "dev-debug.ser head-debug.ser" "dev-release.ser head-release.ser" "head-debug.ser head-debug.ser.mem" "dev-debug.ser dev-release.ser"; do set -- $p; echo "$1 $2: $(wc -l < $1) $(wc -l < $2) lines, $(diff $1 $2 | /usr/bin/grep -c '^[<>]') differ"; done
