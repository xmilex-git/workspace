#!/bin/bash
# ycsb-node.sh — runs ON a perf server inside `perfsrv.sh exec <run> <sha12> 'bash ../ycsb-node.sh ...'`
# (cwd = the run's out/, CUBRID = the pushed install, CUBRID_DATABASES = the run's databases/).
#   ycsb-node.sh load                      create the ycsb DB with this install, load RECORDS rows, stop, keep a copy in <run>/pristine
#   ycsb-node.sh run <label> <C|A> <round> copy pristine over the DB, start server + broker, warm up, run SECS seconds, stop
# The YCSB kit (cubrid-perftools-internal ycsb/ycsb: lib/, workloads/, cubrid/) lies in <run>/ycsb.
# PRE="chrt -b 0" starts cub_master and cub_server under another scheduling policy (a scheduler-sensitivity probe).
# TARGET=<ops/s> paces the measured run at that total rate (YCSB -target), to compare latencies at one offered load.
# FOLD=1 makes the broker hand its clients to the server (DIRECT_HANDOFF=ON, the default is OFF = cub_cas).
# Conf: the standard perf conf with max_clients=250 (100 client threads; a folded session is a server client).
# Exception to unit_tests/fold (#739): release performance benchmark on perf-node0/1 (UNIT_TESTS builds cannot be timed).
set -u
R=$(cd .. && pwd); Y=$R/ycsb; O=$PWD
RECORDS=${RECORDS:-1000000}; THREADS=${THREADS:-100}; SECS=${SECS:-120}; WARM=${WARM:-300000}; BPORT=33000
export PATH=$CUBRID/bin:$PATH
export CUBRID_TMP="$R/tmp"
mkdir -p "$CUBRID_TMP"
DBD=$CUBRID_DATABASES/ycsb
sed -i 's/^max_clients=.*/max_clients=250/' "$CUBRID/conf/cubrid.conf"
{ echo "[broker]"; echo "MASTER_SHM_ID=30001"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
  echo "[%ycsb]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=$THREADS"; echo "MAX_NUM_APPL_SERVER=$THREADS"
  echo "APPL_SERVER_SHM_ID=30000"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=OFF"
  echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"; [ "${FOLD:-0}" = 1 ] && echo "DIRECT_HANDOFF=ON"; } > "$CUBRID/conf/cubrid_broker.conf"
CP=$CUBRID/jdbc/cubrid_jdbc.jar; for f in $Y/lib/*.jar; do CP=$CP:$f; done
URL="jdbc:cubrid:localhost:$BPORT:ycsb:dba::"
yc() { java -cp "$CP" com.yahoo.ycsb.Client -db com.yahoo.ycsb.db.JdbcDBClient -P "$1" -P $Y/cubrid/cubrid.properties -p db.url="$URL" -p recordcount=$RECORDS -threads "$3" "${@:4}" "$2"; }
up() {
  ${PRE:-} cubrid server start ycsb > "$O/$1.start" 2>&1 < /dev/null || { echo "ABORT: server start"; tail -3 "$O/$1.start"; exit 2; }
  cubrid broker start > "$O/$1.bstart" 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 "$O/$1.bstart"; exit 2; }
}
down() { cubrid broker stop > "$O/$1.bstop" 2>&1 < /dev/null; cubrid server stop ycsb > "$O/$1.stop" 2>&1 < /dev/null; cubrid service stop > "$O/$1.sstop" 2>&1 < /dev/null; }
case "${1:?load|run}" in
load)
  [ -e "$R/pristine" ] && { echo "ABORT: pristine exists"; exit 2; }
  mkdir -p "$DBD"
  (cd "$DBD" && cubrid createdb -F "$DBD" --db-volume-size=4G --log-volume-size=512M -r ycsb en_US > "$O/createdb.out" 2>&1) || { echo "ABORT: createdb"; tail -3 "$O/createdb.out"; exit 2; }
  csql -S -u dba ycsb -i $Y/cubrid/create_table.sql > "$O/create_table.out" 2>&1
  up load
  yc $Y/workloads/workloadc -load 20 > "$O/load.out" 2>&1
  echo "LOAD $(grep -E '^\[OVERALL\], Throughput|^\[INSERT\], (Operations|Return)' "$O/load.out" | tr '\n' ' ') rows=$(csql -u dba -c 'select count(*) from usertable' ycsb | grep -E '^ +[0-9]+' | tr -d ' ')"
  down load
  cp -a "$DBD" "$R/pristine" && echo "PRISTINE $(du -sh "$R/pristine" | cut -f1) $(ls "$R/pristine" | tr '\n' ' ')"
  ;;
run)
  L=${2:?label}; W=${3:?C|A}; N=${4:?round}; T=$L-$W-$N
  case $W in C) WF=$Y/workloads/workloadc;; A) WF=$Y/workloads/workloada;; *) exit 2;; esac
  cp -a "$R/pristine/." "$DBD/" || { echo "ABORT: restore"; exit 2; }
  up $T
  yc $Y/workloads/workloadc -t $THREADS -p operationcount=$WARM > "$O/$T.warm" 2>&1
  [ -n "${HOOK:-}" ] && { bash "$HOOK" $T > "$O/$T.hook" 2>&1 & }
  yc $WF -t $THREADS -p operationcount=2000000000 -p maxexecutiontime=$SECS ${TARGET:+-target $TARGET} > "$O/$T.out" 2>&1
  wait
  cas=$(pgrep -c cub_cas); srv=$(ps -o nlwp= -C cub_server | tr -d ' ')
  down $T
  g() { grep -E "^\[$1\], $2" "$O/$T.out" | awk -F', ' '{printf "%.1f", $3}'; }
  echo "RESULT $L $W round=$N tput=$(g OVERALL Throughput) read_ops=$(g READ Operations) read_avg_us=$(g READ AverageLatency) read_p95_us=$(g READ 95th) read_p99_us=$(g READ 99th) upd_ops=$(g UPDATE Operations) upd_avg_us=$(g UPDATE AverageLatency) upd_p99_us=$(g UPDATE 99th) errors=[$(grep -E 'Return=[^0]' "$O/$T.out" | tr '\n' ' ')] cas=$cas server_threads=$srv"
  ;;
esac
