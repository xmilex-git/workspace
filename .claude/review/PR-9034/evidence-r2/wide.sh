# usage: wide.sh <label>: 1,000 INT columns, 8 rows, no statistics, 6 recompiles in one session, twice
D=$(dirname $0); source $D/env.sh $1
{ printf 'drop table if exists w; create table w (id int primary key'; for i in $(seq 1 1000); do printf ', c%04d int' $i; done; echo ');'
  for r in 1 2 3 4 5 6 7 8; do echo "insert into w (id, c0001) values ($r, $r);"; done; echo 'commit;'; } > $D/wide.sql
csql -u dba pr9034 -i $D/wide.sql > $D/wide-$1-setup.out 2>&1
for run in 1 2; do
  { echo ';time on'; for k in 1 2 3 4 5 6; do echo 'select /*+ recompile */ count(1) from w;'; done; } | csql -u dba pr9034 > $D/wide-$1-$run.out 2>&1
  echo "wide $1 run $run: $(/usr/bin/grep -oE 'Time: [0-9.]+ sec' $D/wide-$1-$run.out | tr '\n' ' ')"
done
uptime
