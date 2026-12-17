#!/bin/bash
# alternates base/head/head-off, 3 rounds; one measurement = sum of statements 2..6 of one csql -S run
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
one() { L=$1; F=$2
  export CUBRID=$S/runtime/$L/CUBRID PATH=$S/runtime/$L/CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/runtime/$L/CUBRID/lib CUBRID_DATABASES=$S/db/$L CUBRID_TMP=$S/t/$L
  cd $S/db/$L/radb
  l0=$(cut -d' ' -f1 /proc/loadavg)
  t=$(csql -S -u dba -i $S/q/$F radb 2>&1 | /usr/bin/grep -oE 'selected\. \([0-9.]+ sec' | /usr/bin/grep -oE '[0-9.]+' | tail -5 | awk '{s+=$1} END{printf "%.4f", s}')
  echo "$L $F sum5=$t load_before=$l0 load_after=$(cut -d' ' -f1 /proc/loadavg)"
}
for r in 1 2 3; do
  for w in w1 w2; do one base-release $w.sql; one head-release $w.sql; one head-release ${w}_off.sql; done
done
