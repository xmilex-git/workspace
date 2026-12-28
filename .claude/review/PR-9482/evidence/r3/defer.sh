# defer.sh <tag> <bt>: deferred aborts. V: the PL callback is the deadlock victim. P: a PARALLEL_ENABLE function fails inside a parallel section.
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh $1; BT=$2
sed -i '/^read_only/d;/^use_system_malloc/d' $CUBRID/conf/cubrid.conf
probe () { rm -f bt.raw; sudo -n $(command -v bpftrace) $BT -o bt.raw > bt.err 2>&1 & for i in $(seq 1 40); do /usr/bin/grep -q ready bt.raw 2>/dev/null && break; sleep 0.5; done; }
unprobe () { sudo -n pkill -INT -f "bpftrace $BT"; sleep 1; echo "-- events"; sort -n bt.raw | /usr/bin/grep -v "ready\|FSlot\|^$" | cut -d' ' -f2- > $1.ev; cut -d' ' -f2 $1.ev | sort | uniq -c | tr '\n' ' '; echo; }
$CTL start $DB > start.out 2>&1; /usr/bin/grep RESULT start.out
cat > mk3.sql <<'Q'
drop table if exists p, z, w2, big;
create table p (k int, x int) partition by hash (k) partitions 4;
insert into p values (1, 10), (2, 20), (3, 30);
create index ip on p (k);
create table z (k int, v int);
create table w2 (id int primary key, v int);
insert into w2 select rownum, 0 from table ({0,1,2,3,4,5,6,7,8,9}) a, table ({0,1,2,3,4,5,6,7,8,9}) b, table ({0,1,2,3,4,5,6,7,8,9}) c;
create table big (id int, v int, s varchar (200));
insert into big select rownum, 1 + mod (rownum, 3), md5 (rownum) || md5 (rownum + 1) || md5 (rownum + 2) || md5 (rownum + 3) from table ({0,1,2,3,4,5,6,7,8,9}) a, table ({0,1,2,3,4,5,6,7,8,9}) b, table ({0,1,2,3,4,5,6,7,8,9}) c, table ({0,1,2,3,4,5,6,7,8,9}) d, table ({0,1,2,3,4}) e;
create or replace function u (i int) return int as
begin
  update w2 set v = v + 1 where id = 1;
  return i;
end;
create or replace function fp (i int) return int parallel_enable as
  v int;
begin
  select sr.next_value into v from db_root;
  return v;
end;
create or replace function okp (i int) return int parallel_enable as
begin
  return i;
end;
Q
csql -u dba -i mk3.sql $DB > mk3.out 2>&1; /usr/bin/grep -A2 ERROR mk3.out
printf '%s\n' 'set trace on;' 'select /*+ ORDERED USE_NL(p) PARALLEL(4) */ count (*) from big b, p where p.k = b.v and okp (p.x) > 0 and b.id < 600;' 'show trace;' > t.sql
timeout 60 csql -u dba -i t.sql $DB > t.out 2>&1; /usr/bin/grep -i "parallel workers\|ERROR\|^ *[0-9]* *$" t.out | head -5
probe
printf '%s\n' 'update w2 set v = 5 where id between 500 and 900;' 'update w2 set v = 5 where id = 1;' 'select sleep (4);' 'update w2 set v = 5 where id = 2;' 'commit;' > v2.sql
printf '%s\n' 'update w2 set v = 7 where id = 2;' 'insert into z select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a.k, u (p.x) from a, p where p.k = a.k;' 'commit;' > v1.sql
timeout 40 csql -u dba --no-auto-commit -i v2.sql $DB > V2.out 2>&1 & j=$!; sleep 1.5; timeout 40 csql -u dba --no-auto-commit -i v1.sql $DB > V1.out 2>&1; wait $j; for f in V1 V2; do echo "$f: $(/usr/bin/grep -A2 ERROR $f.out | tr '\n' ' ' | cut -c1-260)"; done
unprobe V; tail -14 V.ev | cut -c1-120; echo "pid $(srvpid)"
$CTL stop $DB > stop.out 2>&1; echo read_only=yes >> $CUBRID/conf/cubrid.conf; $CTL start $DB > start.out 2>&1; /usr/bin/grep RESULT start.out
probe
timeout 60 csql -u dba -c "select /*+ ORDERED USE_NL(p) PARALLEL(4) */ count (*) from big b, p where p.k = b.v and fp (p.x) > 0" $DB 2>&1 | /usr/bin/grep -v '^$' | cut -c1-200 | head -4
sleep 3; unprobe P; /usr/bin/grep -n "Abort\|Held\|Gone" P.ev | cut -c1-90 | tail -14; echo "pid $(srvpid)"
$CTL stop $DB > stop.out 2>&1; /usr/bin/grep RESULT stop.out
