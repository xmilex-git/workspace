# run.sh <tag>: read_only=yes server; A: hornetmj's query, B: the function catches the error, C: it locks p again after a DDL of another session
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh $1
/usr/bin/grep -q '^read_only' $CUBRID/conf/cubrid.conf || echo 'read_only=yes' >> $CUBRID/conf/cubrid.conf
$CTL start $DB 2>&1 | /usr/bin/grep RESULT
off=$(nm $CUBRID/lib/libcubrid.so | awk '/partition_Num_kept_preds/{print $1}')
kept () { [ -n "$off" ] || { echo -; return; }; python3 -I - $(srvpid) $off <<'P'
import sys,struct
pid,off=sys.argv[1],int(sys.argv[2],16)
base=min(int(l.split('-')[0],16) for l in open('/proc/%s/maps'%pid) if 'libcubrid.so' in l)
f=open('/proc/%s/mem'%pid,'rb',0); f.seek(base+off); print(struct.unpack('i',f.read(4))[0])
P
}
st () { echo "## $1: pid $(srvpid) kept $(kept)"; }
q () { timeout 60 csql -u dba -c "$2" $DB > $1.out 2>&1; /usr/bin/grep -v '^$' $1.out | cut -c1-200 | head -${3:-8}; }
H='/*+ ORDERED USE_NL(p) NO_PARALLEL_QUERY */'
ddl () { CUBRID_READ_ONLY=no timeout 50 csql -u dba --sysadm --write-on-standby -c "$1" $DB > ddl.out 2>&1; echo "ddl [$1]: $(/usr/bin/grep -c ERROR ddl.out) errors, end $(date +%T.%N | cut -c1-12)"; /usr/bin/grep ERROR ddl.out; }
st start
( sleep 1.5; ddl "alter table p add partition partitions 1" ) &
echo "C start $(date +%T.%N | cut -c1-12)"; q C "select $H a.k, g (p.x) from a, p where p.k = a.k and a.k = 1"; echo "C end $(date +%T.%N | cut -c1-12)"; wait %1; sleep 1; st C
ddl "alter table p coalesce partition 1"; st "after a DDL that frees the entry"
q A "select $H a.k, f (p.x) from a, p where p.k = a.k"; sleep 4; st A
q B "select $H a.k, g0 (p.x) from a, p where p.k = a.k"; sleep 4; st B
q D "select $H a.k, d (p.x) from a, p where p.k = a.k"; sleep 1; st D
q R "select count (*), sum (x) from p"; ddl "drop table p"; st dropped
$CTL stop $DB 2>&1 | /usr/bin/grep RESULT
