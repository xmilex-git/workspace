#!/bin/bash
# tcprop.sh <label> <db>: a fresh table, then the proposed query at once, 6 times over
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; O=$S/tcp-$L; mkdir -p $O
{ for k in $(seq 6); do cat <<'Q'
drop table if exists q_29073;
create table q_29073 (a int, b int not null, c varchar (200), primary key (b)) partition by hash (b) partitions 3;
create index i_q_29073 on q_29073 (a, b);
insert into q_29073 select null, rownum, repeat ('x', 150) from db_class x, db_class y, db_class z limit 60000;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;
select /*+ PARALLEL (4) */ max (a), count (*) from q_29073;
Q
done; echo "drop table q_29073;"; } > $O/t.sql
bash $S/q.sh $L $DB $O/t.sql > $O/t.out
echo "$L fresh tables x3 queries: $(/usr/bin/grep -E '^ +NULL +[0-9]+' $O/t.out | awk '{print $2}' | paste -sd' ' ) err: $(/usr/bin/grep -c ERROR $O/t.out)"
