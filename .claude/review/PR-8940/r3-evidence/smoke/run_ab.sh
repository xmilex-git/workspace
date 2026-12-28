#!/bin/bash
# r3 size A/B: develop 9506a1b8e2 CI (optdebug, release) vs head 0e30e8d826 (optdebug, release)
cd /home/cubrid/dev/workspace
R=$PWD/.git_ignored_dir/scratch/pr8940/runtime; O=$PWD/.git_ignored_dir/scratch/pr8940/r3/out; S3=.git_ignored_dir/scratch/pr8940/r3/smoke
one () { local inst=$1 l=$2
  timeout 1800 bash $S3/small_probe.sh $inst $l > $O/small-$l.out 2>&1
  timeout 1800 bash $S3/size_ab.sh $inst $l > $O/size-$l.out 2>&1
  timeout 1800 bash $S3/size_null.sh $inst $l > $O/null-$l.out 2>&1
  timeout 2400 bash $S3/word_probe2.sh $inst $l > $O/word2-$l.out 2>&1; }
one $R/base-debug/CUBRID ob & one /home/cubrid/optdebug/CUBRID-PR8940 oh & one $R/base-release/CUBRID rb & one /home/cubrid/release/CUBRID-PR8940 rh &
wait
for l in ob oh rb rh; do grep -hE '^[SWX][0-9]|^md5' $O/small-$l.out $O/size-$l.out $O/null-$l.out $O/word2-$l.out | sed "s/^/$l  /"; done
