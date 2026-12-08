#!/bin/bash
# smoke_u3.sh <install>: the HA smoke of map ticket #669 (U3: the log receiver and the log applier are thread
# groups of the server). A two-node cluster in containers (ha/up.sh) on <install>; the same script runs on the
# install before the move, and its OBS lines are the baseline (base.sh). OBS lines are normalized (pids, times,
# LSAs, counts that depend on timing); INFO lines are not compared. TAG names the run directory.
set -u
INST="${1:?install}"
WS=/home/cubrid/dev/workspace; U=$WS/.git_ignored_dir/scratch/fold-v2/u3
TAG=${TAG:-s$$}
RUN_NAME=$TAG.$(date +%m%d%H%M%S)
D=$U/runs/$RUN_NAME
bash $U/ha/down.sh $TAG > /dev/null 2>&1
RUN_NAME=$RUN_NAME EXTRA_CONF="${EXTRA_CONF:-}" bash $U/ha/up.sh $TAG "$INST" 2 > $U/smoke/up-$TAG.out 2>&1 || { echo "ABORT: up"; tail -n 5 $U/smoke/up-$TAG.out; exit 2; }
n() { local k=$1; shift; podman exec ${ENVV:-} u3_${TAG}_n$k bash /probe/node.sh "$@"; }
norm() { sed -E -e 's/pid [0-9]+/pid N/g' -e 's/master [0-9]+,/master N,/' -e 's/[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+ (AM|PM) [0-9\/]+ \([0-9]+\)/TIME/g' -e 's/[0-9]+ \| +[0-9]+/LSA/g' -e 's/\([0-9.]+ sec\)/(T sec)/g' -e 's/(Commit count +: )[0-9]+/\1N/' -e 's/[ \t]+/ /g'; }
obs() { local c=$1; shift; "$@" 2>&1 | norm | /usr/bin/grep -v '^ *$' | sed "s/^/OBS $c: /"; }
procs() { n $1 hb status | /usr/bin/grep -E '^ +(Applylogdb|Copylogdb|Server) '; }
waitfor() { local secs=$1; shift; for _ in $(seq 1 $secs); do "$@" && return 0; sleep 1; done; return 1; }
count_is() { [ "$(n $1 sql "select count(*) from $2" | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')" = "$3" ]; }
mode_is() { n $1 mode | /usr/bin/grep -q "is $2"; }
nprocs_is() { [ "$(procs $1 | /usr/bin/grep -c 'state registered')" = "$2" ]; }
ercodes() { podman exec u3_${TAG}_n$1 sh -c "grep -h -o 'ERROR CODE = -[0-9]*' '/home/CUBRID/log/$2' 2>/dev/null | sort -u | tr '\n' ' '"; }

echo "INFO install: $INST libcubrid $(sha256sum "$INST"/lib/libcubrid.so.11.5 | cut -c1-12)"
bash $U/ha/start.sh $TAG 2 > $U/smoke/start-$TAG.out 2>&1
obs start-mode-n1 n 1 mode; obs start-mode-n2 n 2 mode
waitfor 30 nprocs_is 1 3; waitfor 30 nprocs_is 2 3
obs start-procs-n1 procs 1; obs start-procs-n2 procs 2
echo "INFO malloc env of the servers: n1 $(podman exec u3_${TAG}_n1 sh -c 'tr "\0" "\n" < /proc/$(pgrep -x cub_server)/environ | grep -c "^MALLOC_"') n2 $(podman exec u3_${TAG}_n2 sh -c 'tr "\0" "\n" < /proc/$(pgrep -x cub_server)/environ | grep -c "^MALLOC_"'), use_system_malloc lines in cubrid.conf $(podman exec u3_${TAG}_n1 grep -c '^use_system_malloc=yes' /home/CUBRID/conf/cubrid.conf)"

commits() { n 2 run cubrid applyinfo -L /home/CUBRID/databases/hadb_hanode1 -a hadb | /usr/bin/grep 'Commit count' | /usr/bin/grep -o '[0-9]*$'; }
sleep 5; C0=$(commits); obs applyinfo-start-n2 sh -c "podman exec u3_${TAG}_n2 bash /probe/node.sh run cubrid applyinfo -L /home/CUBRID/databases/hadb_hanode1 -a hadb | /usr/bin/grep -E 'count|rc='"

# 2. replication
n 1 sql "create table t (id int primary key, v varchar(20)); insert into t select rownum, 'seed' from db_class a, db_class b where rownum <= 1000" > /dev/null
waitfor 30 count_is 2 t 1000; echo "OBS repl-count-n2: $(n 2 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')"

# 3. applyinfo on the slave, local and with the master's log header
# every commit record of the master's log is counted, the ones of its own applier too: only what the two statements add is compared
C1=$(commits); echo "INFO commit counts n2: start $C0, after the statements $C1"; echo "INFO commit delta n2: $((C1 - C0)) (not compared: when the master's applier commits its own catalog rows depends on timing)"
sleep 5	# the applier is a page behind for a moment after the rows are seen
obs applyinfo-n2 n 2 run cubrid applyinfo -L /home/CUBRID/databases/hadb_hanode1 -r hanode1 -a hadb
obs applyinfo-local-n2 n 2 run cubrid applyinfo -L /home/CUBRID/databases/hadb_hanode1 -a hadb

# 4. the error log files of the two groups
echo "OBS erfiles-n2: $(podman exec u3_${TAG}_n2 sh -c 'cd /home/CUBRID/log && ls | grep -E "copylogdb|applylogdb" | sort | tr "\n" " "')"
# -191 (the peer's server cannot be reached) is logged when a retry falls into a moment the peer is down or not up yet
echo "OBS ercodes-copylogdb-n2: $(ercodes 2 'hadb@hanode1_copylogdb.err' | sed 's/ERROR CODE = -191 //')"
echo "INFO receiver connect failures n2: $(podman exec u3_${TAG}_n2 sh -c "grep -c 'ERROR CODE = -191' '/home/CUBRID/log/hadb@hanode1_copylogdb.err'")"
# -82 (the copy log is not there yet) is logged or not by which group started first
echo "OBS ercodes-applylogdb-n2: $(ercodes 2 'hadb@localhost_applylogdb_hadb_hanode1.err' | sed 's/ERROR CODE = -82 //')"

# 5. stop and start of each group on the slave
obs copylogdb-stop n 2 hb copylogdb stop hadb hanode1; waitfor 20 nprocs_is 2 2; obs copylogdb-stop-procs procs 2
obs copylogdb-start n 2 hb copylogdb start hadb hanode1; waitfor 20 nprocs_is 2 3; obs copylogdb-start-procs procs 2
obs applylogdb-stop n 2 hb applylogdb stop hadb hanode1; waitfor 20 nprocs_is 2 2; obs applylogdb-stop-procs procs 2
obs applylogdb-start n 2 hb applylogdb start hadb hanode1; waitfor 20 nprocs_is 2 3; obs applylogdb-start-procs procs 2
n 1 sql "insert into t values (2001, 'after-restart')" > /dev/null
waitfor 30 count_is 2 t 1001; echo "OBS repl-after-restart-n2: $(n 2 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')"

# 5b. the hand-run tools: started by a user, stopped by SIGTERM; then cub_master's own start again
for u in copylogdb applylogdb; do
  n 2 hb $u stop hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 2
  case $u in
    copylogdb) a="-L /home/CUBRID/databases/hadb_hanode1 -m sync hadb@hanode1"; pat='^cub_admin copylogdb' ;;
    *) a="-L /home/CUBRID/databases/hadb_hanode1 --max-mem-size=500 hadb@localhost"; pat='^cub_admin applylogdb' ;;
  esac
  podman exec -d u3_${TAG}_n2 bash /probe/node.sh bg hand_$u cub_admin $u $a
  waitfor 20 nprocs_is 2 3; obs hand-$u-procs procs 2
  echo "INFO maps hand-$u n2: $(n 2 maps)"
  podman exec u3_${TAG}_n2 pkill -TERM -f "$pat"
  waitfor 40 n 2 bgdone hand_$u; obs hand-$u-exit n 2 bgout hand_$u
  sleep 3; obs hand-$u-after-term procs 2
  n 2 hb $u stop hadb hanode1 > /dev/null 2>&1; waitfor 20 nprocs_is 2 2
  n 2 hb $u start hadb hanode1 > /dev/null; waitfor 20 nprocs_is 2 3
done
obs hand-procs-restored procs 2
n 1 sql "insert into t values (2004, 'after-hand')" > /dev/null
waitfor 30 count_is 2 t 1002; echo "OBS repl-after-hand-n2: $(n 2 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')"

# 6. a log receiver attaches to a server in maintenance
n 2 mode -m maintenance > /dev/null; obs maint-mode-n2 n 2 mode
n 1 hb copylogdb stop hadb hanode2 > /dev/null; waitfor 20 nprocs_is 1 2
n 1 hb copylogdb start hadb hanode2 > /dev/null; waitfor 20 nprocs_is 1 3; obs maint-procs-n1 procs 1
sleep 3
obs maint-applyinfo-n1 sh -c "podman exec u3_${TAG}_n1 bash /probe/node.sh run cubrid applyinfo -L /home/CUBRID/databases/hadb_hanode2 hadb | /usr/bin/grep -E 'HA server state|rc='"
n 2 mode -m standby > /dev/null; waitfor 20 mode_is 2 standby; obs maint-back-n2 n 2 mode

# 7. the slave's server dies: cub_master starts it and its groups again
podman exec u3_${TAG}_n2 sh -c 'kill -9 $(pgrep -x cub_server)'
sleep 3; waitfor 90 nprocs_is 2 3; obs crash-procs-n2 procs 2
n 1 sql "insert into t values (2002, 'after-crash')" > /dev/null
waitfor 60 count_is 2 t 1003; echo "OBS repl-after-crash-n2: $(n 2 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')"

# 8. the master node dies: the slave becomes active
podman exec u3_${TAG}_n1 sh -c 'kill -9 $(pgrep -x cub_master) $(pgrep -x cub_server) $(pgrep -f "cub_admin (copy|apply)logdb") 2>/dev/null'
waitfor 90 mode_is 2 active; obs failover-mode-n2 n 2 mode
obs failover-insert-n2 sh -c "podman exec u3_${TAG}_n2 bash /probe/node.sh sql \"insert into t values (2003, 'after-failover')\" | /usr/bin/grep -E 'affected|ERROR|rc='"

# 9. the old master comes back as a slave and catches up
n 1 hb start > /dev/null 2>&1
waitfor 90 mode_is 1 standby; obs failback-mode-n1 n 1 mode
waitfor 60 count_is 1 t 1004; echo "OBS repl-failback-n1: $(n 1 sql 'select count(*) from t' | /usr/bin/grep -E '^ +[0-9]+$' | tr -d ' ')"
waitfor 30 nprocs_is 1 3; obs failback-procs-n1 procs 1

# 10. heartbeat stop
obs hb-stop-n1 sh -c "podman exec u3_${TAG}_n1 bash /probe/node.sh hb stop | tail -n 1"
obs hb-stop-n2 sh -c "podman exec u3_${TAG}_n2 bash /probe/node.sh hb stop | tail -n 1"
for k in 1 2; do
  echo "INFO processes n$k: $(n $k ps | awk '{print $3, $4}' | sort | uniq -c | tr '\n' ';')"
  echo "INFO daemons n$k: $(n $k ps | /usr/bin/grep -c -E 'copylogdb|applylogdb')"
done
for k in 1 2; do echo "INFO maps end n$k: $(n $k maps)"; done
echo "INFO cores: $(find $D/cores $D/n1/CUBRID $D/n2/CUBRID -name 'core*' -type f 2>/dev/null | wc -l)"
echo "INFO asserts: $(/usr/bin/grep -l -r -E 'Assertion|CRASH|FATAL ERROR' $D/n1/CUBRID/log $D/n2/CUBRID/log 2>/dev/null | wc -l)"
[ "${KEEP:-0}" = 1 ] || bash $U/ha/down.sh $TAG > /dev/null 2>&1
echo "INFO run dir: $D"
