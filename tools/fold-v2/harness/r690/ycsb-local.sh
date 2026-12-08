#!/bin/bash
# ycsb-local.sh — workspace #690: YCSB C and A on THIS host, the fold before the request-end fix (libcubrid of 26f2e65d2c,
# base) against the fold after it (head), release builds, through a DIRECT_HANDOFF=ON broker. Both sides run in the one
# prefix ~/release/CUBRID-cas-fold-v2: only libcubrid.so.11.5 differs, and the side's saved copy (scratch/ws690/lib-before,
# lib-after) is put into the prefix before its run (cubrid-build P14); the RESULT line carries its sha. The settings are those of
# m662/ycsb-node.sh (1M rows, 100 client threads, 300000 warm-up operations, 120 s); the conf is the perf servers'
# standard one with data_buffer_size=4G, cubrid_port_id=1702 and max_clients=250. The server runs on CPUs 32-47 (the
# 16 hyperthreads of NUMA node 0 this session may use), the YCSB client on 48-63 (node 1).
#   ycsb-local.sh load                         create and load the DB with the base install, keep a copy (pristine)
#   ycsb-local.sh run <base|head> <C|A> <n>    one timed run; PROFILE=1 adds a 30 s perf record of cub_server
# Run under flock .git_ignored_dir/scratch/fold-v2/gate.lock. This host's numbers do not stand for the perf servers'.
set -u
WS=/home/cubrid/dev/workspace; R=$WS/.git_ignored_dir/scratch/ws690/ycsb; Y=/home/cubrid/dev/cubrid-perftools-internal/ycsb/ycsb
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RECORDS=${RECORDS:-1000000}; THREADS=${THREADS:-100}; SECS=${SECS:-120}; WARM=${WARM:-300000}; BPORT=36250
SCPU=32-47; CCPU=48-63
O=$R/out; mkdir -p $O $R/databases
LIBS=$WS/.git_ignored_dir/scratch/ws690; PFX=$HOME/release/CUBRID-cas-fold-v2
inst() { case $1 in base) cp -p $LIBS/lib-before/libcubrid.so.11.5 $PFX/lib/;; head) cp -p $LIBS/lib-after/libcubrid.so.11.5 $PFX/lib/;; *) exit 2;; esac; echo $PFX; }
setup() { # $1 = base|head
  export CUBRID=$(inst $1) CUBRID_DATABASES=$R/databases; export PATH=$CUBRID/bin:$PATH
  [ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
  cp $CUBRID/conf/cubrid.conf $O/saved-$1-cubrid.conf; cp $CUBRID/conf/cubrid_broker.conf $O/saved-$1-cubrid_broker.conf
  trap "cubrid broker stop > /dev/null 2>&1 < /dev/null; $CTL stop ycsb > /dev/null 2>&1; cp $O/saved-$1-cubrid.conf $CUBRID/conf/cubrid.conf; cp $O/saved-$1-cubrid_broker.conf $CUBRID/conf/cubrid_broker.conf; cp -p $LIBS/lib-after/libcubrid.so.11.5 $PFX/lib/" EXIT
  printf '%s\n' '[service]' 'service=server' '[common]' 'data_buffer_size=4G' 'log_buffer_size=256M' 'sort_buffer_size=8M' \
    'parallelism=32' 'max_parallel_workers=100' 'error_log_size=2000000000' 'max_clients=250' 'cubrid_port_id=1702' \
    'log_max_archives=0' 'stored_procedure=no' > $CUBRID/conf/cubrid.conf
  { echo "[broker]"; echo "MASTER_SHM_ID=36252"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
    echo "[%ycsb]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=$THREADS"; echo "MAX_NUM_APPL_SERVER=$THREADS"
    echo "APPL_SERVER_SHM_ID=36253"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=OFF"
    echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"; echo "DIRECT_HANDOFF=ON"; } > $CUBRID/conf/cubrid_broker.conf
  CP=$CUBRID/jdbc/cubrid_jdbc.jar; for f in $Y/lib/*.jar; do CP=$CP:$f; done
}
URL="jdbc:cubrid:localhost:$BPORT:ycsb:dba::"
yc() { taskset -c $CCPU java -cp "$CP" com.yahoo.ycsb.Client -db com.yahoo.ycsb.db.JdbcDBClient -P "$1" -P $Y/cubrid/cubrid.properties -p db.url="$URL" -p recordcount=$RECORDS -threads "$3" "${@:4}" "$2"; }
up() {
  taskset -c $SCPU $CTL start ycsb > "$O/$1.start" 2>&1 || { echo "ABORT: server start"; tail -3 "$O/$1.start"; exit 2; }
  taskset -c $SCPU cubrid broker start > "$O/$1.bstart" 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 "$O/$1.bstart"; exit 2; }
}
down() { cubrid broker stop > "$O/$1.bstop" 2>&1 < /dev/null; $CTL stop ycsb > "$O/$1.stop" 2>&1; }
load_line() { echo "load=$(cut -d' ' -f1-3 /proc/loadavg) other_cub_servers=$(pgrep -c -x cub_server) compilers=$(pgrep -c -x cc1plus) tlc_java=$(pgrep -c -f tlc2.TLC)"; }
case "${1:?load|run}" in
load)
  [ -e "$R/pristine" ] && { echo "ABORT: pristine exists"; exit 2; }
  setup base; DBD=$CUBRID_DATABASES/ycsb; mkdir -p "$DBD"
  (cd "$DBD" && cubrid createdb -F "$DBD" --db-volume-size=4G --log-volume-size=512M -r ycsb en_US < /dev/null > "$O/createdb.out" 2>&1) || { echo "ABORT: createdb"; tail -3 "$O/createdb.out"; exit 2; }
  csql -S -u dba ycsb -i $Y/cubrid/create_table.sql > "$O/create_table.out" 2>&1
  up load
  yc $Y/workloads/workloadc -load 20 > "$O/load.out" 2>&1
  echo "LOAD $(/usr/bin/grep -E '^\[OVERALL\], Throughput|^\[INSERT\], (Operations|Return)' "$O/load.out" | tr '\n' ' ') rows=$(csql -u dba -c 'select count(*) from usertable' ycsb | /usr/bin/grep -E '^ +[0-9]+' | tr -d ' ')"
  down load
  cp -a "$DBD" "$R/pristine" && echo "PRISTINE $(du -sh "$R/pristine" | cut -f1)"
  ;;
run)
  L=${2:?base|head}; W=${3:?C|A}; N=${4:?round}; T=$L-$W-$N
  setup $L; DBD=$CUBRID_DATABASES/ycsb
  case $W in C) WF=$Y/workloads/workloadc;; A) WF=$Y/workloads/workloada;; *) exit 2;; esac
  cp -a "$R/pristine/." "$DBD/" || { echo "ABORT: restore"; exit 2; }
  before=$(load_line)
  up $T
  yc $Y/workloads/workloadc -t $THREADS -p operationcount=$WARM > "$O/$T.warm" 2>&1
  spid=$(pgrep -u $USER -f "cub_server ycsb\$" | head -1)
  if [ "${PROFILE:-0}" = 1 ]; then
    (sleep 30; perf record -F 499 -g -p $spid -o $O/$T.perf.data -- sleep 30 > $O/$T.perf.out 2>&1) &
  fi
  yc $WF -t $THREADS -p operationcount=2000000000 -p maxexecutiontime=$SECS > "$O/$T.out" 2>&1
  wait
  srv=$(ps -o nlwp= -p $spid | tr -d ' '); aff=$(taskset -pc $spid | sed 's/.*: //')
  down $T
  g() { /usr/bin/grep -E "^\[$1\], $2" "$O/$T.out" | awk -F', ' '{printf "%.1f", $3}'; }
  echo "RESULT $L $W round=$N profile=${PROFILE:-0} tput=$(g OVERALL Throughput) read_ops=$(g READ Operations) read_avg_us=$(g READ AverageLatency) read_p95_us=$(g READ 95th) read_p99_us=$(g READ 99th) upd_ops=$(g UPDATE Operations) upd_avg_us=$(g UPDATE AverageLatency) upd_p99_us=$(g UPDATE 99th) errors=[$(/usr/bin/grep -E 'Return=' "$O/$T.out" | /usr/bin/grep -v 'Return=0' | tr '\n' ' ')] server_threads=$srv server_cpus=$aff sha=$(sha256sum $CUBRID/lib/libcubrid.so.11.5 | cut -c1-12) before[$before] after[$(load_line)]"
  ;;
esac
