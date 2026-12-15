#!/bin/bash
# tpcc-node.sh — runs ON a perf server inside `perfsrv.sh exec <run> <sha12> 'bash ../tpcc-node.sh ...'`
# (cwd = the run's out/, CUBRID = the pushed install, CUBRID_DATABASES = the run's databases/), as perf/ycsb-node.sh.
#   tpcc-node.sh load                    generate WH warehouses (benchmarksql load), createdb, schema, loaddb (CS), FKs and
#                                        indexes, statistics; stop; keep a copy in <run>/tpcc-pristine
#   tpcc-node.sh run <label> <round>     copy the pristine DB over the DB, start server + broker (DIRECT_HANDOFF=ON), run
#                                        jTPCC with no think time: RAMP s ramp-up, then MEAS s measured; stop
# The benchmarksql kit (dist/, lib/, run/, load/load + create.sql + index.sql) lies in <run>/benchmarksql.
# Conf: the standard perf conf with max_clients=250.
# Exception to unit_tests/fold (#739): release performance benchmark on perf-node0/1 (UNIT_TESTS builds cannot be timed).
set -u
R=$(cd .. && pwd); B=$R/benchmarksql; O=$PWD
WH=${WH:-10}; NT=${NT:-40}; RAMP=${RAMP:-30}; MEAS=${MEAS:-150}; BPORT=33100
export PATH=$CUBRID/bin:$PATH
export CUBRID_TMP="$R/tmp"
mkdir -p "$CUBRID_TMP"
DBD=$CUBRID_DATABASES/tpcdb
sed -i 's/^max_clients=.*/max_clients=250/' "$CUBRID/conf/cubrid.conf"
{ echo "[broker]"; echo "MASTER_SHM_ID=30011"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
  echo "[%tpcc]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=$((NT + 10))"; echo "MAX_NUM_APPL_SERVER=$((NT + 10))"
  echo "APPL_SERVER_SHM_ID=30010"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=OFF"
  echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"; echo "DIRECT_HANDOFF=ON"; } > "$CUBRID/conf/cubrid_broker.conf"
up() {
  cubrid server start tpcdb > "$O/$1.start" 2>&1 < /dev/null || { echo "ABORT: server start"; tail -3 "$O/$1.start"; exit 2; }
  cubrid broker start > "$O/$1.bstart" 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 "$O/$1.bstart"; exit 2; }
}
down() { cubrid broker stop > "$O/$1.bstop" 2>&1 < /dev/null; cubrid server stop tpcdb > "$O/$1.stop" 2>&1 < /dev/null; cubrid service stop > "$O/$1.sstop" 2>&1 < /dev/null; }
cnt() { csql -u dba -c "select count(*) from $1" tpcdb 2> /dev/null | /usr/bin/grep -E '^ +[0-9]+ *$' | tr -d ' '; }
TABLES="warehouse district customer history orders new_order order_line item stock"
case "${1:?load|run}" in
load)
  [ -e "$R/tpcc-pristine" ] && { echo "ABORT: pristine exists"; exit 2; }
  mkdir -p "$R/tpcc-data" && (cd "$R/tpcc-data" && $B/load/load $WH > "$O/gen.out" 2>&1) || { echo "ABORT: gen"; exit 2; }
  mkdir -p "$DBD"
  (cd "$DBD" && cubrid createdb -F "$DBD" --db-volume-size=4G --log-volume-size=512M -r tpcdb en_US > "$O/tpcc-createdb.out" 2>&1) || { echo "ABORT: createdb"; tail -3 "$O/tpcc-createdb.out"; exit 2; }
  up tpcc-load
  csql -u dba -i $B/load/create.sql tpcdb > "$O/tpcc-create.out" 2>&1
  for t in $TABLES; do
    [ -s "$R/tpcc-data/load_data/$t.txt" ] || continue
    cubrid loaddb -l --no-statistics -d "$R/tpcc-data/load_data/$t.txt" -t $t --CS-mode -u dba -c 10000 tpcdb > "$O/tpcc-loaddb-$t.out" 2>&1 < /dev/null
  done
  csql -u dba -i $B/load/index.sql tpcdb > "$O/tpcc-index.out" 2>&1
  echo "LOAD tpcc wh=$WH warehouse=$(cnt warehouse) customer=$(cnt customer) orders=$(cnt orders) order_line=$(cnt order_line) stock=$(cnt stock)"
  down tpcc-load
  cp -a "$DBD" "$R/tpcc-pristine" && echo "PRISTINE $(du -sh "$R/tpcc-pristine" | cut -f1)"
  ;;
run)
  L=${2:?label}; N=${3:?round}; T=tpcc-$L-$N
  cp -a "$R/tpcc-pristine/." "$DBD/" || { echo "ABORT: restore"; exit 2; }
  up $T
  printf '%s\n' 'driver=cubrid.jdbc.driver.CUBRIDDriver' "conn=jdbc:cubrid:localhost:$BPORT:tpcdb:::" 'user=dba' 'password=' \
    "dbPoolSize=$NT" "warehouses=$WH" "terminals=$NT" 'runTxnsPerTerminal=0' "measureInterval=$MEAS" "rampUp=$RAMP" 'rampDown=0' \
    'waitScale=0' 'rampUpWaitScale=0' 'newOrderWeight=45' 'paymentWeight=43' 'orderStatusWeight=4' 'deliveryWeight=4' 'stockLevelWeight=4' > "$O/$T.props"
  (cd $B/run && java -cp .:$CUBRID/jdbc/cubrid_jdbc.jar:../lib/commons-dbcp-1.4-p2.jar:../lib/commons-pool-1.6.jar:../lib/log4j-1.2.17.jar:../lib/apache-log4j-extras-1.1.jar:../dist/BenchmarkSQL-4.1.jar \
    -Dprop="$O/$T.props" jTPCC > "$O/$T.jtpcc" 2>&1)
  srv=$(ps -o nlwp= -C cub_server | tr -d ' ')
  down $T
  g() { /usr/bin/grep -E "$1" "$O/$T.jtpcc" | tail -1 | sed -E 's/.*= *//; s/ .*//'; }  # log4j lines start with a date
  fails=$(/usr/bin/grep -E '^\s*.*\* (New-Order|Payment|Order-Status|Delivery|Stock-Level) ' "$O/$T.jtpcc" | head -5 | awk -F'/' '{gsub(/[ ,]/,"",$3); s+=$3} END {print s+0}')
  echo "RESULT $L TPCC round=$N tpmC=$(g 'Measured tpmC') tpmTOTAL=$(g 'Measured tpmTOTAL') txns=$(g 'Measured Number of all transactions') failed=$fails errors=$(/usr/bin/grep -ciE 'exception|error' "$O/$T.jtpcc") server_threads=$srv"
  ;;
esac
