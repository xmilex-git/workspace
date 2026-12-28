# run2.sh <tag>: P abort deferred by a parallel section, E relock with three rows, V deadlock victim in the function, S stand-alone. Memory check on.
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh $1
ddl () { CUBRID_READ_ONLY=no timeout 50 csql -u dba --sysadm --write-on-standby -c "$1" $DB > ddl.out 2>&1; echo "ddl [${1:0:70}]: $(/usr/bin/grep -c ERROR ddl.out) errors"; /usr/bin/grep ERROR ddl.out; }
q () { timeout 60 csql -u dba -c "$2" $DB > $1.out 2>&1; /usr/bin/grep -v '^$' $1.out | cut -c1-200 | head -${3:-8}; }
st () { echo "## $1: pid $(srvpid)"; }
sed -i '/^read_only/d;/^use_system_malloc/d;/^parallel_scan_page_threshold/d' $CUBRID/conf/cubrid.conf; echo use_system_malloc=yes >> $CUBRID/conf/cubrid.conf
export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
$CTL start $DB 2>&1 | /usr/bin/grep RESULT
cat > mk2.sql <<'Q'
drop table if exists p, big, z, w2;
create table p (k int, x int) partition by hash (k) partitions 4;
insert into p values (1, 10), (2, 20), (3, 30);
create index ip on p (k);
create table big (id int primary key, v int, s varchar (200));
insert into big select rownum, 10 * (1 + mod (rownum, 3)), md5 (rownum) || md5 (rownum + 1) || md5 (rownum + 2) || md5 (rownum + 3) from table ({0,1,2,3,4,5,6,7,8,9}) a, table ({0,1,2,3,4,5,6,7,8,9}) b, table ({0,1,2,3,4,5,6,7,8,9}) c, table ({0,1,2,3,4,5,6,7,8,9}) d, table ({0,1,2,3,4}) e;
create table z (k int, v int);
create table w2 (id int primary key, v int);
insert into w2 values (1, 0), (2, 0);
create or replace function u (i int) return int as
begin
  update w2 set v = v + 1 where id = 1;
  return i;
end;
Q
csql -u dba -i mk2.sql $DB > mk2.out 2>&1; /usr/bin/grep -A2 ERROR mk2.out; st made
# V: the other session has row 1, waits for row 2 that the outer statement's transaction has
printf '%s\n' ';autocommit off' 'update w2 set v = 5 where id = 1;' 'select sleep (2);' 'update w2 set v = 5 where id = 2;' 'commit;' > v2.sql
printf '%s\n' ';autocommit off' 'update w2 set v = 7 where id = 2;' 'select sleep (4);' 'insert into z select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a.k, u (p.x) from a, p where p.k = a.k;' 'select count(*) from p;' 'commit;' > v1.sql
timeout 40 csql -u dba -i v2.sql $DB > V2.out 2>&1 & j=$!; sleep 1; timeout 40 csql -u dba -i v1.sql $DB > V1.out 2>&1; wait $j; for f in V1 V2; do echo "$f: $(/usr/bin/grep -A2 ERROR $f.out | tr '\n' ' ' | cut -c1-260)"; done; st V
$CTL stop $DB 2>&1 | /usr/bin/grep RESULT
echo read_only=yes >> $CUBRID/conf/cubrid.conf; $CTL start $DB 2>&1 | /usr/bin/grep RESULT
echo "set trace on; select /*+ PARALLEL(4) */ count (*) from big b where b.v = 10; show trace;" > t.sql; csql -u dba -i t.sql $DB 2>&1 > t.out; /usr/bin/grep -i -o 'parallel[^,)]*' t.out | head -3
q P "select /*+ ORDERED USE_NL(p) */ a.k, p.x, (select /*+ PARALLEL(4) */ count (*) from big b where b.v = p.x and f (b.id) > 0) c from a, p where p.k = a.k"; sleep 4; st P
( sleep 1.5; ddl "alter table p remove partitioning; alter table p partition by hash (x) partitions 4" ) & j=$!
q E "select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a.k, g (p.x) from a, p where p.k = a.k"; wait $j; sleep 4; st E
$CTL stop $DB 2>&1 | /usr/bin/grep RESULT
timeout 60 csql -S -u dba -c "select /*+ ORDERED USE_NL(p) */ a.k, f (p.x) from a, p where p.k = a.k" $DB 2>&1 | /usr/bin/grep -v '^$' | cut -c1-200 | head -5; echo "S exit"
