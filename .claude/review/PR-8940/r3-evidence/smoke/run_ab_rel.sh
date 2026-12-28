#!/bin/bash
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out; S3=.git_ignored_dir/scratch/pr8940/r3/smoke
one () { local inst=$1 l=$2
  timeout 1800 bash $S3/small_probe2.sh $inst $l > $O/small2-$l.out 2>&1
  timeout 1800 bash $S3/small_probe.sh $inst $l > $O/small-$l.out 2>&1
  timeout 1800 bash $S3/size_ab.sh $inst $l > $O/size-$l.out 2>&1
  timeout 1800 bash $S3/size_null.sh $inst $l > $O/null-$l.out 2>&1
  timeout 2400 bash $S3/word_probe2.sh $inst $l > $O/word2-$l.out 2>&1; }
one $R/base-release/CUBRID rb & one /home/cubrid/release/CUBRID-PR8940 rh &
wait
for l in rb rh; do grep -hE '^[SWXY][0-9]|^md5' $O/small2-$l.out $O/small-$l.out $O/size-$l.out $O/null-$l.out $O/word2-$l.out | sed "s/^/$l  /"; done
