#!/bin/bash
# pstat-run.sh: 2 rounds of base / head / head-off over q0..q4
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
for r in 1 2; do
  for f in q0 q1 q2 q3 q4; do
    bash $S/bin/pstat2.sh base-release $S/q/$f.sql
    bash $S/bin/pstat2.sh head-release $S/q/$f.sql
    [ $f != q0 ] && bash $S/bin/pstat2.sh head-release $S/q/${f}_off.sql
  done
done
