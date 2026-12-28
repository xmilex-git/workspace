L=$1; G=$2; . $P0/sh/lib.sh
prep(){ q "drop table if exists t1, t2, t3, tins;" > /dev/null; csql -u dba $DB >> prep.log 2>&1 <<'S'
create table tins (a int);
create table t1 (a int); insert into t1 values (1); create table t2 (a int); insert into t2 values (1); create table t3 (a int); insert into t3 values (1);
update statistics on t1, t2, t3;
insert into t1 select rownum from db_class x, db_class y limit 500; insert into t2 select rownum from db_class x, db_class y limit 500; insert into t3 select rownum from db_class x, db_class y limit 500;
S
}
case $G in g3a) opts=("");; g3b) opts=("with no histogram");; esac
for ddl in "alter table t2 add column z int;" "drop table t2;"; do for opt in "${opts[@]}"; do for ac in on off; do
 prep; hold s1 "$ddl"
 fl=""; [ $ac = off ] && fl=--no-auto-commit
 rm -f s2.f; mkfifo s2.f; csql -u dba $fl $DB < s2.f > s2.log 2>&1 & p=$!; exec 9> s2.f
 echo "set transaction lock timeout 1;
insert into tins values (1);
update statistics on all classes $opt;
insert into tins values (2);
select 'n='||count(*) from tins;" >&9
 mark 9 s2.log || say "s2 TIMEOUT"
 timeout 10 cubrid lockdb $DB > $O/lock.txt 2>/dev/null
 # locks of the session of the statement, which is still connected
 nl=$(grep -acE "Tran_index = +[0-9]+, Granted_mode" $O/lock.txt)
 bye s1 "rollback;"; [ $ac = off ] && echo "commit;" >&9; echo ";exit" >&9; exec 9>&-; wait $p
 h=$(q "select 'h='||group_concat(class_of) from _db_histogram where cast(class_of as varchar) like 't%'" | grep -a "h=" )
 say "timeout|${ddl%% *}|${opt:-default}|autocommit=$ac|t1=$(rows t1) t2=$(rows t2) t3=$(rows t3)|granted=$nl|tins=$(q 'select count(*) from tins' | sed -n 's/^ *\([0-9][0-9]*\) *$/\1/p')|$(sum s2.log)"
done; done; done
