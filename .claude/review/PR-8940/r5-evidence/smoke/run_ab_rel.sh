#!/bin/bash
# r4 size A/B (release): develop 9506a1b8e2 CI release (rb, port 1706) vs head 634c3d7ee4 local release (rh, port 1707)
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out; S4=.git_ignored_dir/scratch/pr8940/r5/smoke
one () { local inst=$1 l=$2 p
  for p in hm_probe hm2_probe mid_tail_probe small_probe small_probe2 size_ab size_null word_probe2 r5_probe; do
    timeout 2400 bash $S4/$p.sh $inst $l > $O/$p-$l.out 2>&1
  done; }
one $R/base-release/CUBRID rb & one /home/cubrid/release/CUBRID-PR8940 rh &
wait
for l in rb rh; do grep -hE '^([BKNSWXYZ][0-9 ]|YJ|YT|R4)|^md5' $O/*-$l.out | sed "s/^/$l  /"; done
