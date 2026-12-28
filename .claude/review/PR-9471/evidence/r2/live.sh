#!/bin/bash
# live.sh <label> <db> <reps>: cached plans beside two sessions that append and roll back; the right count is 100000
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; N=$3; O=$S/live-$L; mkdir -p $O; W=; R=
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
for t in n2 p2; do for w in 1 2; do
  { for i in $(seq 3000); do echo "insert into $t select 200000+$w*1000000+rownum, 200000+$w*1000000+rownum, 'w' from db_class x, db_class y limit 600;"; echo "rollback;"; done; } > $O/w$w$t.sql
  bash $S/bin/q.sh $L $DB $O/w$w$t.sql --no-auto-commit > $O/w$w$t.out & W="$W $!"
done; done
sleep 1
i=0; declare -A Q
for q in "select max(a), count(*) from @" "select max(a), count(b), min(b) from @" "select /*+ NO_PARALLEL_SCAN */ max(a), count(*), count(b) from @"; do for t in n2 p2; do
  i=$((i+1)); Q[$i]="${q/@/$t}"
  { echo "set trace on;"; for k in $(seq $N); do echo "${Q[$i]};"; echo "show trace;"; done; } > $O/r$i.sql
  bash $S/bin/q.sh $L $DB $O/r$i.sql > $O/r$i.out & R="$R $!"
done; done
wait $R; kill $W 2>/dev/null; wait 2>/dev/null
for k in $(seq $i); do
  echo "$L [${Q[$k]}] $(/usr/bin/grep -E '^ +[0-9]+( +[0-9]+)+ *$' $O/r$k.out | awk '{$1=$1;print}' | sort | uniq -c | awk '{c=$1;$1="";printf "%s x%d;",$0,c}') gave-up: $(/usr/bin/grep -cE 'SCAN \(table.*\((heap|index|btree) time: [0-9]+, fetch: [1-9]' $O/r$k.out) parallel: $(/usr/bin/grep -cE 'parallel workers: [1-9]' $O/r$k.out) err: $(/usr/bin/grep -c ERROR $O/r$k.out)"
done
