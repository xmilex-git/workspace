#!/bin/bash
# ycsb-local.sh — m662/ycsb-node.sh for this host: a private install (INST), the claimed ports, everything pinned to CPUS.
#   INST=<install> LABEL=<l> ycsb-local.sh load              create DB <scratch>/db-<l>/ycsb, load, keep pristine-<l>
#   INST=<install> LABEL=<l> [FOLD=1] ycsb-local.sh run <C|A> <round>
#   INST=<install> LABEL=<l> [FOLD=1] ycsb-local.sh up|down   (server+broker for a manual probe; `run` body split)
set -u
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/p99
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
Y=/home/cubrid/dev/cubrid-perftools-internal/ycsb/ycsb
L=${LABEL:?LABEL}; export CUBRID=${INST:?INST}; export CUBRID_DATABASES=$S/db-$L; export CUBRID_TMP=/home/cubrid/.p99t-$L
export PATH=$CUBRID/bin:/usr/bin:/bin:$PATH; export LD_LIBRARY_PATH=$CUBRID/lib; export CUBRID_SERVER_CTL_LOGDIR=$S/ctl
RECORDS=${RECORDS:-1000000}; THREADS=${THREADS:-100}; SECS=${SECS:-120}; WARM=${WARM:-300000}
PORT=1709; BPORT=36900; CPUS=${CPUS:-32-39}; O=$S/out; DBD=$CUBRID_DATABASES/ycsb
mkdir -p $O $CUBRID_DATABASES $CUBRID_TMP $S/ctl
T="taskset -c $CPUS"
conf() {
  cat > $CUBRID/conf/cubrid.conf <<CONF
[service]
service=server
[common]
data_buffer_size=${DBUF:-4G}
log_buffer_size=256M
sort_buffer_size=8M
parallelism=32
max_parallel_workers=100
error_log_size=2000000000
max_clients=250
cubrid_port_id=$PORT
log_max_archives=0
stored_procedure=no
double_write_buffer_size=0
${EXTRA_CONF:-}
CONF
  { echo "[broker]"; echo "MASTER_SHM_ID=36901"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
    echo "[%ycsb]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=$THREADS"; echo "MAX_NUM_APPL_SERVER=$THREADS"
    echo "APPL_SERVER_SHM_ID=36900"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=${SQL_LOG:-OFF}"
    echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"; [ "${FOLD:-0}" = 1 ] && echo "DIRECT_HANDOFF=ON"; } > $CUBRID/conf/cubrid_broker.conf
}
CP=$CUBRID/jdbc/cubrid_jdbc.jar; for f in $Y/lib/*.jar; do CP=$CP:$f; done
URL="jdbc:cubrid:localhost:$BPORT:ycsb:dba::"
yc() { $T java -cp "$CP" com.yahoo.ycsb.Client -db com.yahoo.ycsb.db.JdbcDBClient -P "$1" -P $Y/cubrid/cubrid.properties -p db.url="$URL" -p recordcount=$RECORDS -threads "$3" "${@:4}" "$2"; }
up() {
  conf
  $T bash $CTL start ycsb > $O/$1.start 2>&1 || { echo "ABORT: server start"; tail -5 $O/$1.start; exit 2; }
  $T cubrid broker start > $O/$1.bstart 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 $O/$1.bstart; exit 2; }
}
down() { cubrid broker stop > $O/$1.bstop 2>&1 < /dev/null; bash $CTL stop ycsb > $O/$1.stop 2>&1; /usr/bin/grep -E '^(RESULT|MASTER)' $O/$1.stop | tr '\n' ' '; echo; }
case "${1:?load|run|up|down}" in
load)
  [ -e $S/pristine-$L ] && { echo "ABORT: pristine exists"; exit 2; }
  mkdir -p $DBD; conf
  (cd $DBD && cubrid createdb -F $DBD --db-volume-size=4G --log-volume-size=512M -r ycsb en_US > $O/$L-createdb.out 2>&1) || { echo "ABORT: createdb"; tail -3 $O/$L-createdb.out; exit 2; }
  csql -S -u dba ycsb -i $Y/cubrid/create_table.sql > $O/$L-create_table.out 2>&1
  up $L-load
  yc $Y/workloads/workloadc -load 20 > $O/$L-load.out 2>&1
  echo "LOAD $(/usr/bin/grep -E '^\[OVERALL\], Throughput|^\[INSERT\], (Operations|Return)' $O/$L-load.out | tr '\n' ' ') rows=$(timeout 120 csql -u dba -c 'select count(*) from usertable' ycsb | /usr/bin/grep -E '^ +[0-9]+' | tr -d ' ')"
  down $L-load
  cp -a $DBD $S/pristine-$L && echo "PRISTINE $(du -sh $S/pristine-$L | cut -f1)"
  ;;
up) up $L-manual; echo UP;;
down) down $L-manual;;
run)
  W=${2:?C|A}; N=${3:?round}; R=$L-$W-$N
  case $W in C) WF=$Y/workloads/workloadc;; A) WF=$Y/workloads/workloada;; *) exit 2;; esac
  cp -a $S/pristine-$L/. $DBD/ || { echo "ABORT: restore"; exit 2; }
  load0=$(cut -d' ' -f1-3 /proc/loadavg)
  up $R
  yc $Y/workloads/workloadc -t $THREADS -p operationcount=$WARM > $O/$R.warm 2>&1
  [ -n "${HOOK:-}" ] && { bash $HOOK $R > $O/$R.hook 2>&1 & }
  yc $WF -t $THREADS -p operationcount=2000000000 -p maxexecutiontime=$SECS ${YARGS:-} > $O/$R.out 2>&1
  wait
  cas=$(pgrep -c -u cubrid cub_cas); srv=$(ps -o nlwp= -p $(pgrep -u cubrid -f "cub_server ycsb" | head -1) | tr -d ' ')
  down $R > /dev/null
  g() { /usr/bin/grep -E "^\[$1\], $2" $O/$R.out | awk -F', ' '{printf "%.1f", $3}'; }
  echo "RESULT $L $W round=$N tput=$(g OVERALL Throughput) read_ops=$(g READ Operations) read_avg_us=$(g READ AverageLatency) read_p95_us=$(g READ 95th) read_p99_us=$(g READ 99th) read_max_us=$(g READ MaxLatency) upd_avg_us=$(g UPDATE AverageLatency) upd_p99_us=$(g UPDATE 99th) errors=[$(/usr/bin/grep -E 'Return=[^0]' $O/$R.out | tr '\n' ' ')] cas=$cas server_threads=$srv cpus=$CPUS load_before=[$load0]" | tee -a $S/results.txt
  ;;
esac
