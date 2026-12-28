. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh head-debug
cd $CUBRID_DATABASES
cat > t0.sql <<'S'
drop table if exists tt;
create table tt (id int primary key, v int) partition by hash(id) partitions 4;
insert into tt select rownum, 0 from db_class limit 40;
S
csql -u dba -i t0.sql rdb > t0.out 2>&1
rec(){ sudo -n timeout $2 /home/cubrid/.nix-profile/bin/bpftrace --unsafe $R/slots.bt > $R/raw-$1.txt 2> $R/raw-$1.err & sleep 4; }
cat > t1.sql <<'S'
alter table tt comment = 'zero';
select /*+ ordered use_nl(a,b,c,e) */ count(*) from src x, tt a, tt b, tt c, tt e where x.id <= 2 and a.id=x.id and b.id=a.id+1 and c.id=b.id+1 and e.id=c.id+1;
update tt set v = v+1 where id = 3;
alter table tt comment = 'one';
update tt set v = v+1 where id = 3;
alter table tt coalesce partition 1;
select /*+ ordered use_nl(a,b,c,e) */ count(*) from src x, tt a, tt b, tt c, tt e where x.id <= 2 and a.id=x.id and b.id=a.id+1 and c.id=b.id+1 and e.id=c.id+1;
S
rec nested 9; csql -u dba -i t1.sql rdb > t1.out 2>&1; wait
for i in $(seq 1 6); do echo "update tt set v = v+1 where id between 1 and 9;"; done > t2.sql
echo "alter table tt comment = 'two';" > t3.sql
rec conc 9
csql -u dba -i t3.sql rdb > t3.out 2>&1; for n in $(seq 1 12); do csql -u dba -i t2.sql rdb > t2.$n.out 2>&1 & done; for k in 1 2 3; do csql -u dba -i t3.sql rdb >> t3.out 2>&1; done; sleep 5; wait
echo "select id, v from tt where id in (3, 9, 10) order by id;" > t4.sql; csql -u dba -i t4.sql rdb | /usr/bin/grep -E "^ +[0-9]"
/usr/bin/grep -h ERROR t0.out t1.out t2.*.out t3.out | sort | uniq -c
