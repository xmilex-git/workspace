# mem.sh: 320 tables with 2 partitions, one session once, 16 sessions 4 times; the counter is read from the server's memory
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/scripts/env.sh new-release
export CUBRID_DATABASES=/bench/ssd/pr9482-mem; cd $CUBRID_DATABASES; touch databases.txt
[ -f rvmem ] || cubrid createdb --db-volume-size=256M --log-volume-size=128M rvmem en_US.utf8 > createdb.out 2>&1 </dev/null
$CTL start rvmem 2>&1 | /usr/bin/grep RESULT
pid=$(for p in $(pgrep -u cubrid cub_server); do tr '\0' ' ' < /proc/$p/cmdline | /usr/bin/grep -q rvmem && echo $p; done | head -1)
off=$(nm $CUBRID/lib/libcubrid.so | awk '/partition_Num_kept_preds/{print $1}')
cnt(){ python3 -I - $pid $off <<'P'
import sys,struct
pid,off=sys.argv[1],int(sys.argv[2],16)
base=min(int(l.split('-')[0],16) for l in open('/proc/%s/maps'%pid) if 'libcubrid.so' in l)
f=open('/proc/%s/mem'%pid,'rb',0); f.seek(base+off); print(struct.unpack('i',f.read(4))[0])
P
}
s(){ echo "$1: kept=$(cnt) RssAnon_kB=$(awk '/RssAnon/{print $2}' /proc/$pid/status)"; }
{ echo "autocommit off;"; } > /dev/null
for i in $(seq 1 320); do echo "create table m$i (k int primary key, v int) partition by hash (k) partitions 2; insert into m$i values (1, 0);"; done > mk.sql
csql -u dba -i mk.sql rvmem > mk.out 2>&1; echo "tables: errors=$(/usr/bin/grep -c ERROR mk.out)"
for i in $(seq 1 320); do echo "update m$i set v=1 where k=1;"; done > use.sql
s start; csql -u dba -i use.sql rvmem > use.out 2>&1; s one_session
for r in 1 2 3 4; do for n in $(seq 1 16); do csql -u dba -i use.sql rvmem > use$n.out 2>&1 & done; wait $(jobs -p); s round$r; done
for i in $(seq 1 320); do echo "drop table m$i;"; done > dr.sql; csql -u dba -i dr.sql rvmem > dr.out 2>&1; s dropped
$CTL stop rvmem 2>&1 | /usr/bin/grep RESULT; echo done
