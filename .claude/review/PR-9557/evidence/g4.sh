# partitioned tables and optimizedb: ON ALL CLASSES against ON <table>
L=$1; G=$2; . $P0/sh/lib.sh
csql -u dba $DB > prep.log 2>&1 <<'S'
create table pr (a int, b varchar(20), c int, index i_c (c)) partition by range (a) (partition p0 values less than (300), partition p1 values less than (600), partition p2 values less than maxvalue);
create table ph (a int primary key, b int) partition by hash (a) partitions 5;
create table pl (a int, b int) partition by list (a) (partition l0 values in (0,1), partition l1 values in (2,3,null));
insert into pr select rownum, 'v'||mod(rownum,7), mod(rownum,13) from db_class x, db_class y limit 1000;
insert into ph select rownum, mod(rownum,11) from db_class x, db_class y limit 1000;
insert into pl select mod(rownum,4), rownum from db_class x, db_class y limit 1000;
S
info(){ for t in pr pr__p__p0 pr__p__p1 pr__p__p2 ph ph__p__p0 ph__p__p4 pl pl__p__l0 pl__p__l1; do echo ";info stats dba.$t"; done > i.sql; echo "select cast(class_of as varchar) c, key_attr, null_frequency, bucket_count from _db_histogram where cast(class_of as varchar) like '%p%' order by 1,2;" >> i.sql
 csql -u dba $DB < i.sql 2>&1 | grep -av "timestamp\|Timestamp\|sec)"; }
for o in "" "with fullscan" "with no histogram"; do n=${o// /_}
 q "update statistics on pr, ph, pl $o" > one.log; info > $O/one$n.txt
 q "update statistics on all classes $o" > all.log; info > $O/all$n.txt
 say "partition stats|${o:-default}|lines=$(wc -l < $O/one$n.txt) different=$(diff $O/one$n.txt $O/all$n.txt | grep -c '^[<>]')|$(sum all.log)"; done
# a killed wait
for o in "" "with no histogram"; do q "drop table if exists kt; create table kt (a int); insert into kt values (1)" >/dev/null; hold s1 "drop table kt;"
 q "update statistics on all classes $o" > st.log & t=$!; blocked $t; w=$?
 cp_=$(pgrep -P $t csql || echo $t); timeout 10 cubrid tranlist -s $DB > tl.log 2>&1; tid=$(awk -v p=$cp_ '$0 ~ " " p " " {print $1}' tl.log | sed 's/(.*//' | tr -dc '0-9')
 timeout 10 cubrid killtran -f -i $tid $DB > kill.log 2>&1; sleep 0.5; kill -0 $t 2>/dev/null && live=yes || live=no
 bye s1 "rollback;"; wait $t; say "killtran|${o:-default}|blocked=$w tid=$tid still=$live|stmt: $(sum st.log)|s1: $(sum s1.log)"; done
$CTL stop $DB > /dev/null 2>&1
for a in "" "--no-histogram" ; do cubrid optimizedb $a $DB > ob.log 2>&1; say "optimizedb $a|rc=$?|$(sum ob.log)"; done
cubrid optimizedb --no-histogram-classes=dba.pr,dba.ph $DB > ob.log 2>&1; say "optimizedb skip list|rc=$?|$(tr '\n' ' ' < ob.log | cut -c1-250)"
CUBRID_OPTIMIZATION_LEVEL=2 cubrid optimizedb $DB > ob.log 2>&1; say "optimizedb optimization_level=2|rc=$?|$(tr '\n' ' ' < ob.log | cut -c1-250)"
CUBRID_OPTIMIZATION_LEVEL=513 cubrid optimizedb $DB > ob.log 2>&1; say "optimizedb optimization_level=513|rc=$?|lines=$(wc -l < ob.log)"
csql -S -u dba $DB -c "update statistics on all classes" > sa.log 2>&1; say "csql -S|$(sum sa.log)"
