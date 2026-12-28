#!/bin/bash
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
i=0; for x in "dev-debug 1714 a" "head-debug 1742 b" "dev-release 1743 c" "head-release 1744 d"; do bash $R/arm9.sh $x > $R/out9.${x%% *}.log 2>&1 & done; wait; cat $R/out9.*.log
