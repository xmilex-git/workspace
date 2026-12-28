#!/bin/bash
# many.sh <label> <db>: readers of cached plans on n2 and p2 beside four appending sessions each, for about 40 s
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; O=$S/many-$L; mkdir -p $O $S/live-$L; W=; R=
cat > $O/ddl.sql <<'Q'
drop table if exists n2, p2;
create table n2 (a int, b int not null primary key, c varchar(200));
create index i_n2 on n2 (a, b);
insert into n2 select rownum, rownum, repeat('x',150) from db_class x, db_class y, db_class z limit 100000;
create table p2 (a int, b int not null, c varchar(200), primary key (b)) partition by hash (b) partitions 3;
create index i_p2 on p2 (a, b);
insert into p2 select rownum, rownum, repeat('x',150) from db_class x, db_class y, db_class z limit 100000;
Q
bash $S/bin/q.sh $L $DB $O/ddl.sql > $O/ddl.out
for t in n2 p2; do for w in 1 2 3 4; do
  { for i in $(seq 20000); do echo "insert into $t select 200000+$w*1000000+rownum, 200000+$w*1000000+rownum, 'w' from db_class x, db_class y limit 600;"; echo "rollback;"; done; } > $O/w$w$t.sql
  bash $S/bin/q.sh $L $DB $O/w$w$t.sql --no-auto-commit > $O/w$w$t.out & W="$W $!"
done; done
sleep 2
for t in n2 p2; do for c in "count(*)" "count(b)"; do k=$t-${c//[^a-z]/}; [ "$c" = "count(*)" ] && k=$t-star
  { echo "set trace on;"; for n in $(seq 20000); do echo "select max(a), $c from $t;"; echo "show trace;"; done; } > $O/r$k.sql
  ( export CUBRID=$S/rt/$L/CUBRID PATH=$S/rt/$L/CUBRID/bin:$PATH LD_LIBRARY_PATH=$S/rt/$L/CUBRID/lib CUBRID_DATABASES=$S/db/$L CUBRID_TMP=$S/t/$L CUBRID_CHARSET=en_US.utf8; cd $S/db/$L; timeout 40 csql -u dba $DB -i $O/r$k.sql > $O/r$k.out 2>&1 ) & R="$R $!"
done; done
wait $R; for w in $W; do pkill -P $w; done; wait 2>/dev/null
for f in $O/r*.out; do
  echo "$L $(basename $f .out): $(/usr/bin/grep -E '^ +[0-9]+ +[0-9]+ *$' $f | awk '{print $1"/"$2}' | sort | uniq -c | tr '\n' ';') gave-up: $(/usr/bin/grep -cE 'SCAN \(table.*\((heap|index|btree) time: [0-9]+, fetch: [1-9]' $f) parallel: $(/usr/bin/grep -cE 'parallel workers: [1-9]' $f) err: $(/usr/bin/grep -c ERROR $f)"
done
