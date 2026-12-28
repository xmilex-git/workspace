#!/bin/bash
# cs.sh <label>: differential files on a CS server
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; L=$1
bash $S/srv.sh $L start
strip () { sed -E 's/\([0-9.]+ sec\)( Committed\. \([0-9.]+ sec\))?//g'; }
for f in p5 p6 tc; do bash $S/q.sh $L $S/$f.sql | strip > $S/$f.$L.out & done; wait
bash $S/q.sh $L $S/par.sql > $S/par.$L.out; bash $S/q.sh $L $S/repro.sql > $S/repro.$L.out
echo "create table if not exists u (a int); create index u_i on u (a);" > $S/mk.sql; bash $S/q.sh $L $S/mk.sql >/dev/null
cp $S/lock2.sql $S/b2.sql; bash $S/lock.sh $L
bash $S/srv.sh $L stop; ls $S/runtime/$L/CUBRID/log/server/*.err 2>/dev/null | xargs -r /usr/bin/grep -ciE 'assert|internal error'
