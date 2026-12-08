#!/bin/bash
# trace_u3.sh <instrumented install> <scenario>: one recorded run of map ticket #669's trace validation
# (cubrid-tla TRACE.md). A two-node cluster on the install of the instrumented scratch worktree; every cub_master
# and cub_server writes its TLATRACE lines to <run>/n<k>/CUBRID/log/tlatrace/. The run directory is printed last;
# mktrace.py turns it into the data modules. EXTRA_HA / EXTRA_CONF as for ha/up.sh.
set -u
INST="${1:?instrumented install}"; SC="${2:?scenario}"
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u3
TAG=tr$SC
RUN_NAME=$TAG.$(date +%m%d%H%M%S)
D=$U/runs/$RUN_NAME
bash $U/ha/down.sh $TAG > /dev/null 2>&1
RUN_NAME=$RUN_NAME EXTRA_CONF="${EXTRA_CONF:-}" EXTRA_HA="${EXTRA_HA:-}" bash $U/ha/up.sh $TAG "$INST" 2 > $U/trace/up-$TAG.out 2>&1 || { echo "ABORT: up"; tail -n 5 $U/trace/up-$TAG.out; exit 2; }
for k in 1 2; do podman exec u3_${TAG}_n$k mkdir -p /home/CUBRID/log/tlatrace; done
n() { local k=$1; shift; podman exec u3_${TAG}_n$k bash /probe/node.sh "$@"; }
x() { local k=$1; shift; podman exec u3_${TAG}_n$k sh -c "$*"; }
procs() { n $1 hb status | /usr/bin/grep -E '^ +(Applylogdb|Copylogdb|Server) '; }
waitfor() { local secs=$1; shift; for _ in $(seq 1 $secs); do "$@" && return 0; sleep 1; done; echo "NOTE waitfor gave up: $*"; return 1; }
count_is() { [ "$(n $1 sql "select count(*) from $2" | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')" = "$3" ]; }
mode_is() { n $1 mode | /usr/bin/grep -q "is $2"; }
nprocs_is() { [ "$(procs $1 | /usr/bin/grep -c 'state registered')" = "$2" ]; }
group_gone() { ! procs $1 | /usr/bin/grep -q "$2"; }
secs() { date +%s.%N | cut -c1-14; }
timed() { local t0=$(secs); "$@"; echo "TIME $(echo "$(secs) - $t0" | bc) s: $*" >&2; }
P1=/home/CUBRID/databases/hadb_hanode1
echo "INFO scenario $SC install $INST libcubrid $(sha256sum "$INST"/lib/libcubrid.so.11.5 | cut -c1-12)"
bash $U/ha/start.sh $TAG 2 > $U/trace/start-$TAG.out 2>&1
waitfor 40 nprocs_is 1 3; waitfor 40 nprocs_is 2 3
n 1 sql "create table t (id int primary key, v varchar(20)); insert into t select rownum, 'seed' from db_class a, db_class b where rownum <= 1000" > /dev/null
waitfor 30 count_is 2 t 1000
case $SC in
  basic)   # stop and start of each group, then the heartbeat stops
    for u in copylogdb applylogdb; do
      timed n 2 hb $u stop hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 2
      n 2 hb $u start hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 3
    done
    n 1 sql "insert into t values (2001, 'x')" > /dev/null; waitfor 30 count_is 2 t 1001 ;;
  failover)  # the standby is behind when its peer dies: it stays to-be-active until its applier is done
    n 2 hb applylogdb stop hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 2
    n 1 sql "insert into t select rownum + 10000, 'lag' from db_class a, db_class b, db_class c where rownum <= 60000" > /dev/null
    n 2 hb applylogdb start hadb hanode1 > /dev/null
    x 1 'kill -9 $(pgrep -x cub_master) $(pgrep -x cub_server)'
    waitfor 120 mode_is 2 active; n 2 mode
    echo "INFO rows on n2 after the promotion: $(n 2 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')" ;;
  restarts)  # the applier ends in error, then by its memory limit; the server dies
    x 2 'touch /home/CUBRID/log/tlatrace/fail_applier'
    n 1 sql "insert into t values (3001, 'err')" > /dev/null
    waitfor 30 count_is 2 t 1001; waitfor 30 nprocs_is 2 3
    echo "INFO applier error codes n2: $(x 2 "grep -h -o 'ERROR CODE = -[0-9]*' /home/CUBRID/log/hadb@localhost_applylogdb_hadb_hanode1.err | sort | uniq -c | tr '\n' ' '")"
    x 2 'kill -9 $(pgrep -x cub_server)'
    sleep 3; waitfor 90 nprocs_is 2 3
    n 1 sql "insert into t values (3002, 'crash')" > /dev/null; waitfor 60 count_is 2 t 1002 ;;
  memlimit)  # EXTRA_HA=ha_apply_max_mem_size=<small>: the applier ends at its memory limit and is started again
    n 1 sql "insert into t select rownum + 20000, 'mem' from db_class a, db_class b, db_class c where rownum <= 80000" > /dev/null
    waitfor 120 count_is 2 t 81000
    echo "INFO applier error codes n2: $(x 2 "grep -h -o 'ERROR CODE = -[0-9]*' /home/CUBRID/log/hadb@localhost_applylogdb_hadb_hanode1.err | sort | uniq -c | tr '\n' ' '")" ;;
  waits)   # a stop at the wait points of MAP.md
    # the owner record names another peer: the applier sleeps and asks again
    n 2 hb applylogdb stop hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 2
    x 2 'printf "%-10d %s %s" 1 hadb /home/CUBRID/databases/hadb_other > /home/CUBRID/var/APPLYLOGDB/hadb && echo "TLATRACE seq=$(awk "{printf \"%d\", \$1 * 1000000000}" /proc/uptime) a=EnvRecord p=hadb_other" >> /home/CUBRID/log/tlatrace/tlatrace.0.log'
    n 2 hb applylogdb start hadb hanode1 > /dev/null; sleep 3
    n 1 sql "insert into t (id, v) values (4000, 'owner')" > /dev/null; sleep 8	# the record is asked for at the first commit applied
    echo "INFO wait owner-record: $(x 2 "cat /home/CUBRID/log/tlatrace/tlatrace.*.log | grep -c 'a=LockCheck.*r=refused'") refusals"
    timed n 2 hb applylogdb stop hadb hanode1 > /dev/null; timed waitfor 20 group_gone 2 Applylogdb
    x 2 'rm -f /home/CUBRID/var/APPLYLOGDB/hadb && echo "TLATRACE seq=$(awk "{printf \"%d\", \$1 * 1000000000}" /proc/uptime) a=EnvClear p=hadb_other" >> /home/CUBRID/log/tlatrace/tlatrace.0.log'
    # the copy log is not there
    n 2 hb copylogdb stop hadb hanode1 > /dev/null; waitfor 20 group_gone 2 Copylogdb
    x 2 "mv $P1 ${P1}.away && mkdir $P1"
    n 2 hb applylogdb start hadb hanode1 > /dev/null; sleep 4
    timed n 2 hb applylogdb stop hadb hanode1 > /dev/null; timed waitfor 20 group_gone 2 Applylogdb
    x 2 'rm -rf /home/CUBRID/databases/hadb_hanode1 && mv /home/CUBRID/databases/hadb_hanode1.away /home/CUBRID/databases/hadb_hanode1' 
    n 2 hb copylogdb start hadb hanode1 > /dev/null; n 2 hb applylogdb start hadb hanode1 > /dev/null; waitfor 30 nprocs_is 2 3
    # a lock wait: a reader of the slave holds the table while the master's ALTER is applied
    podman exec -d u3_${TAG}_n2 bash /probe/node.sh bg holder sh -c '(echo "select count(*) from t;"; sleep 25; echo "commit;") | csql -u dba --no-auto-commit hadb@localhost'
    sleep 2
    n 1 sql "alter table t add column c2 int" > /dev/null; sleep 5
    echo "INFO wait lock: applier lock waits $(n 2 run cubrid lockdb hadb@localhost | /usr/bin/grep -c -i 'applylogdb')"
    timed n 2 hb applylogdb stop hadb hanode1 > /dev/null; timed waitfor 20 group_gone 2 Applylogdb
    waitfor 40 n 2 bgdone holder
    n 2 hb applylogdb start hadb hanode1 > /dev/null; waitfor 30 nprocs_is 2 3
    n 1 sql "insert into t (id, v, c2) values (4001, 'lock', 7)" > /dev/null; waitfor 40 count_is 2 t 1002
    echo "INFO after the owner-record wait: n2 has $(n 2 sql 'select count(*) from t where id = 4000' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ') row of the transaction the stop left unapplied (1 = applied after the restart)"
    echo "INFO after the lock wait: n2 has c2 = $(n 2 sql 'select c2 from t where id = 4001' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ') (7 = the ALTER the stop interrupted was applied after the restart)"
    # the receiver cannot reach its peer
    x 1 'kill -9 $(pgrep -x cub_master) $(pgrep -x cub_server)'; sleep 6
    echo "INFO wait peer-down: receiver registered $(procs 2 | /usr/bin/grep -c Copylogdb)"
    timed n 2 hb copylogdb stop hadb hanode1 > /dev/null; timed waitfor 20 group_gone 2 Copylogdb ;;
  escalate)  # EXTRA_HA=ha_max_process_dereg_confirm=<n>: a group that does not end takes its server with it
    x 2 'touch /home/CUBRID/log/tlatrace/hang_group'
    P0=$(x 2 'pgrep -x cub_server')
    timed n 2 hb applylogdb stop hadb hanode1 > /dev/null
    waitfor 120 sh -c "[ \"\$(podman exec u3_${TAG}_n2 pgrep -x cub_server)\" != \"$P0\" ]"
    x 2 'rm -f /home/CUBRID/log/tlatrace/hang_group'
    sleep 3; waitfor 90 nprocs_is 2 2
    echo "INFO server pid before $P0 after $(x 2 'pgrep -x cub_server'); entries: $(procs 2 | tr '\n' ';')"
    n 2 hb applylogdb start hadb hanode1 > /dev/null; waitfor 30 nprocs_is 2 3
    n 1 sql "insert into t values (5001, 'esc')" > /dev/null; waitfor 60 count_is 2 t 1001 ;;
  *) echo "unknown scenario"; exit 2 ;;
esac
for k in 1 2; do echo "INFO procs n$k: $(procs $k | tr '\n' ';')"; done
n 2 hb stop > /dev/null 2>&1; n 1 hb stop > /dev/null 2>&1
sleep 2
for k in 1 2; do echo "INFO trace lines n$k: $(cat $D/n$k/CUBRID/log/tlatrace/tlatrace.*.log 2>/dev/null | wc -l)"; done
echo "INFO cores: $(find $D/cores -name 'core*' -type f 2>/dev/null | wc -l)"
bash $U/ha/down.sh $TAG > /dev/null 2>&1
echo "INFO run dir: $D"
