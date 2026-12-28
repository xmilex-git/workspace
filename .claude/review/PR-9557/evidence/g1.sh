L=$1; G=$2; . $P0/sh/lib.sh
prep(){ q "drop table if exists ta, ta2, tn, tb, tp;" >/dev/null
 csql -u dba $DB >> prep.log 2>&1 <<'S'
create table tb (a int); insert into tb values (1);
create table ta (a int); insert into ta values (1);
create table tp (a int) partition by hash (a) partitions 4; insert into tp values (1);
update statistics on ta, tb, tp;
insert into ta select rownum from db_class x, db_class y limit 500;
insert into tb select rownum from db_class x, db_class y limit 500;
insert into tp select rownum from db_class x, db_class y limit 500;
S
}
# case NAME DDL
one(){ local n=$1 ddl=$2 end=$3 opt=$4 look=$5 t w s r=""
 prep; hold s1 "$ddl"
 q "update statistics on all classes $opt" > st.log & t=$!
 blocked $t; w=$?; bye s1 "$end;"; wait $t
 for x in $look; do r="$r $x=$(rows $x)"; done
 say "$n|$end|${opt:-default}|waited=$([ $w = 0 ] && echo yes || echo no)|$r | $(sum st.log)"; }
case $G in g1a) opts=("");; g1b) opts=("with fullscan");; g1c) opts=("with no histogram");; esac
for opt in "${opts[@]}"; do
 for end in rollback commit; do
  one drop "drop table ta;" $end "$opt" "ta tb"
  one dropcreate "drop table ta; create table ta (a int); insert into ta select rownum from db_class x, db_class y limit 700;" $end "$opt" "ta"
 done
 one create "create table tn (a int); insert into tn select rownum from db_class x, db_class y limit 700;" commit "$opt" "tn"
 one droppart "drop table tp;" rollback "$opt" "tp tp__p__p0"
 one rename "rename table ta to ta2;" commit "$opt" "ta2"
done
[ $G = g1b ] && exit
[ $G = g1c ] && one alter "alter table ta add column z int;" rollback "with no histogram" "ta"
[ $G = g1c ] && one mkpart "alter table ta partition by hash (a) partitions 3;" commit "with no histogram" "ta ta__p__p0"
one unpart "alter table tp remove partitioning;" commit "${opts[0]}" "tp"
# deadlock: the session that dropped ta goes on to a table that the statement has done
for opt in "${opts[@]}"; do prep; hold s1 "drop table ta;"
 q "update statistics on all classes $opt" > st.log & t=$!; blocked $t; w=$?
 send s1 "drop table tb;"; mark $s1_fd s1.log || say "s1 still waits"
 bye s1 "rollback;"; wait $t
 say "deadlock|${opt:-default}|blocked=$w| stmt: $(sum st.log) | s1: $(sum s1.log) | ta=$(rows ta)"; done
