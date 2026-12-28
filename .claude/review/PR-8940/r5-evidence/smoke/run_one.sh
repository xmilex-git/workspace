#!/bin/bash
# usage: bash run_one.sh <install> <label> : the size probes on one install (r5)
cd /home/cubrid/dev/workspace
O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out; S4=.git_ignored_dir/scratch/pr8940/r5/smoke
for p in hm_probe hm2_probe mid_tail_probe small_probe small_probe2 size_ab size_null word_probe2 r5_probe; do
  timeout 2400 bash $S4/$p.sh $1 $2 > $O/$p-$2.out 2>&1
done
grep -hE '^([BKNSWXYZ][0-9 ]|YJ|YT|R4)|^md5' $O/*-$2.out | sed "s/^/$2  /"
