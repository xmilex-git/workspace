# relock.sh <tag> <bt file>: case C alone under the slot probes; a DDL that changes the partition key runs while g sleeps
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh $1
BT=$2
ddl () { CUBRID_READ_ONLY=no timeout 50 csql -u dba --sysadm --write-on-standby -c "$1" $DB > ddl.out 2>&1; echo "ddl [$1]: $(/usr/bin/grep -c ERROR ddl.out) errors"; /usr/bin/grep ERROR ddl.out; }
$CTL start $DB 2>&1 | /usr/bin/grep RESULT
ddl "create table p (k int, x int) partition by hash (k) partitions 4; insert into p values (1, 10), (2, 20), (3, 30); create index ip on p (k); create table a1 (k int primary key); insert into a1 values (1);"
rm -f bt.raw; sudo -n $(command -v bpftrace) $BT -o bt.raw > bt.err 2>&1 & 
for i in $(seq 1 40); do /usr/bin/grep -q ready bt.raw 2>/dev/null && break; sleep 0.5; done
( sleep 1.5; ddl "alter table p remove partitioning; alter table p partition by hash (x) partitions 4" ) &
j=$!; timeout 60 csql -u dba -c "select /*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */ a1.k, g (p.x) from a1, p where p.k = a1.k" $DB > C.out 2>&1; wait $j; /usr/bin/grep -v '^$' C.out | cut -c1-160
for i in 1 2 3 4 5 6; do timeout 30 csql -u dba -c "select count(*) from p where x = 10" $DB 2>&1 | sed -n '/=====/{n;p}' | tr -d '\n '; done; echo " <- count(*) where x = 10, six runs"
ddl "drop table p; drop table a1"
sudo -n pkill -INT -f "bpftrace $BT" ; sleep 1; sort -n bt.raw | /usr/bin/grep -v ready | sed 's/^[0-9]*\([0-9]\{10\}\) /\1 /' > bt.txt; wc -l bt.txt; cat bt.txt | cut -c1-150 | /usr/bin/grep -v 'FSlot.*pred=0$' | head -70; tail -2 bt.err
echo "pid $(srvpid)"; $CTL stop $DB 2>&1 | /usr/bin/grep RESULT
