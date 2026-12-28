#!/bin/bash
cd /home/cubrid/dev/workspace
( timeout 1500 bash .git_ignored_dir/scratch/pr8940/smoke/size_ab.sh /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8940/runtime/base-release/CUBRID rbase > .git_ignored_dir/scratch/pr8940/smoke/size-rbase.out 2>&1; timeout 1500 bash .git_ignored_dir/scratch/pr8940/smoke/size_null.sh /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8940/runtime/base-release/CUBRID rbase > .git_ignored_dir/scratch/pr8940/smoke/null-rbase.out 2>&1 ) &
p1=$!
( timeout 1500 bash .git_ignored_dir/scratch/pr8940/smoke/size_ab.sh $HOME/release/CUBRID-PR8940 rhead > .git_ignored_dir/scratch/pr8940/smoke/size-rhead.out 2>&1; timeout 1500 bash .git_ignored_dir/scratch/pr8940/smoke/size_null.sh $HOME/release/CUBRID-PR8940 rhead > .git_ignored_dir/scratch/pr8940/smoke/null-rhead.out 2>&1 ) &
p2=$!
wait $p1 $p2
grep -hE '^S[0-9]' .git_ignored_dir/scratch/pr8940/smoke/size-rbase.out .git_ignored_dir/scratch/pr8940/smoke/null-rbase.out | sed 's/^/base  /'
grep -hE '^S[0-9]' .git_ignored_dir/scratch/pr8940/smoke/size-rhead.out .git_ignored_dir/scratch/pr8940/smoke/null-rhead.out | sed 's/^/head  /'
