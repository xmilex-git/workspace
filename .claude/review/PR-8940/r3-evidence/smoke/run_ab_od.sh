#!/bin/bash
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out; S3=.git_ignored_dir/scratch/pr8940/r3/smoke
one () { local inst=$1 l=$2
  timeout 1800 bash $S3/small_probe.sh $inst $l > $O/small-$l.out 2>&1
  timeout 1800 bash $S3/size_ab.sh $inst $l > $O/size-$l.out 2>&1
  timeout 1800 bash $S3/size_null.sh $inst $l > $O/null-$l.out 2>&1
  timeout 2400 bash $S3/word_probe2.sh $inst $l > $O/word2-$l.out 2>&1; }
one $R/base-debug/CUBRID ob & one /home/cubrid/optdebug/CUBRID-PR8940 oh &
wait
for l in ob oh; do grep -hE '^[SWX][0-9]|^md5' $O/small-$l.out $O/size-$l.out $O/null-$l.out $O/word2-$l.out | sed "s/^/$l  /"; done
