L=$1; G=$2; . $P0/sh/lib.sh
csql -u dba $DB > prep.log 2>&1 <<'S'
create table ta (a int); insert into ta values (1);
create table tp (a int) partition by range (a) (partition p0 values less than (100), partition p1 values less than maxvalue);
create view va as select * from ta;
create user u1 groups dba;
update statistics on ta, tp;
S
cnt="select count(*) from _db_class c where c.class_type = 0 and not exists (select 1 from db_partition p where p.partition_class_name = c.class_name)"
say "catalog tables: $(q "$cnt" | sed -n 's/^ *\([0-9][0-9]*\) *$/\1/p')"
case $G in g2a) opts=("");; g2b) opts=("with no histogram");; esac
for opt in "${opts[@]}"; do
 for lv in 1 2 257 258 513 514; do
  printf "set optimization level $lv;\nupdate statistics on all classes $opt;\n" > lv.sql
  csql -u dba $DB -i lv.sql > $O/lv-$lv-${opt// /_}.txt 2>&1
  say "optlevel $lv|${opt:-default}| lines=$(wc -l < $O/lv-$lv-${opt// /_}.txt) plans=$(grep -ac 'Query plan' $O/lv-$lv-${opt// /_}.txt) | $(sum $O/lv-$lv-${opt// /_}.txt)"
 done
 printf "set trace on;\nupdate statistics on all classes $opt;\nshow trace;\n" > tr.sql; csql -u dba $DB -i tr.sql > $O/trace-${opt// /_}.txt 2>&1; say "trace|${opt:-default}|lines=$(wc -l < $O/trace-${opt// /_}.txt)|$(sum $O/trace-${opt// /_}.txt)"
 csql -u u1 $DB -c "update statistics on all classes $opt" > u1.log 2>&1; say "dba member|${opt:-default}|$(sum u1.log)"
 # own transaction: a table that it made, and one that it dropped
 q "drop table if exists tmine, tgone; create table tgone (a int); insert into tgone values (1)" > /dev/null
 printf "create table tmine (a int); insert into tmine select rownum from db_class; drop table tgone;\nupdate statistics on all classes $opt;\ncommit;\n" > own.sql
 csql -u dba --no-auto-commit $DB -i own.sql > own.log 2>&1; say "own tx|${opt:-default}|tmine=$(rows tmine) of $(q 'select count(*) from tmine' | sed -n 's/^ *\([0-9][0-9]*\) *$/\1/p')|$(sum own.log)"
 # repeatable read: a table committed after the snapshot, and one dropped after it
 q "drop table if exists trr, tdd; create table tdd (a int); insert into tdd values (1)" > /dev/null
 hold s2 "set transaction isolation level repeatable read; commit; select count(*) from ta;"
 q "create table trr (a int); insert into trr select rownum from db_class; drop table tdd" > /dev/null
 send s2 "update statistics on all classes $opt;"; bye s2 "commit;"; say "repeatable read|${opt:-default}|trr=$(rows trr)|$(sum s2.log)"
 # after a statement: ROW_COUNT, the transaction
 printf "insert into ta values (7),(8);\nupdate statistics on all classes $opt;\nselect row_count(), last_insert_id();\n" > rc.sql; csql -u dba $DB -i rc.sql > rc.log 2>&1; say "row_count|${opt:-default}|$(sed -n '/===/,$p' rc.log | tr -s ' \n' ' ')"
done
