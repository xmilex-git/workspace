#!/bin/bash
# live.sh <label> <db>: MAX of a filled column while two sessions append and roll back; right answer = 100000, 100000
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; O=$S/live-$L; mkdir -p $O
cat > $O/ddl.sql <<'Q'
drop table if exists n2, p2;
create table n2 (a int, b int not null primary key, c varchar(200));
create index i_n2 on n2 (a, b);
insert into n2 select rownum, rownum, repeat('x',150) from db_class x, db_class y, db_class z limit 100000;
create table p2 (a int, b int not null, c varchar(200), primary key (b)) partition by hash (b) partitions 3;
create index i_p2 on p2 (a, b);
insert into p2 select rownum, rownum, repeat('x',150) from db_class x, db_class y, db_class z limit 100000;
Q
bash $S/q.sh $L $DB $O/ddl.sql > $O/ddl.out
W=; R=
for w in 1 2; do for t in n2 p2; do
  { for i in $(seq 1500); do echo "insert into $t select 200000+$w*1000000+rownum, 200000+$w*1000000+rownum, 'w' from db_class x, db_class y limit 600;"; echo "rollback;"; done; } > $O/w$w$t.sql
  bash $S/q.sh $L $DB $O/w$w$t.sql --no-auto-commit > $O/w$w$t.out & W="$W $!"
done; done
sleep 1
for t in n2 p2; do
  { echo "set trace on;"; for k in $(seq 150); do echo "select max(a), count(*) from $t;"; echo "show trace;"; done; } > $O/r$t.sql
  bash $S/q.sh $L $DB $O/r$t.sql > $O/r$t.out & R="$R $!"
done
wait $R; kill $W 2>/dev/null; wait 2>/dev/null
for t in n2 p2; do
  echo "$L $t values: $(/usr/bin/grep -E '^ +[0-9]+ +[0-9]+ *$' $O/r$t.out | awk '{print $1"/"$2}' | sort | uniq -c | tr '\n' ';') gave-up: $(/usr/bin/grep -cE 'SCAN \(table.*\((heap|index|btree) time: [0-9]+, fetch: [1-9]' $O/r$t.out) workers>0: $(/usr/bin/grep -cE 'parallel workers: [1-9]' $O/r$t.out) err: $(/usr/bin/grep -c ERROR $O/r$t.out)"
done
