#!/bin/bash
# pstat-run2.sh: first statement (buffer empty, pages in OS cache) vs warm statements, head on/off and base
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
for r in 1 2 3; do
  for f in q3c q4c q3w q4w; do
    bash $S/bin/pstat2.sh base-release $S/q/$f.sql
    bash $S/bin/pstat2.sh head-release $S/q/$f.sql
    bash $S/bin/pstat2.sh head-release $S/q/${f}_off.sql
  done
done
