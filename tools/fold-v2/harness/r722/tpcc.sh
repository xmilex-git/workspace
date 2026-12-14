#!/bin/bash
# tpcc.sh — workspace #722 step 1 (D3): the requests a TPC-C transaction makes of the server, develop CAS against
# fold sessions, on THIS host. 10 warehouses, 8 terminals x 500 transactions (benchmarksql, a copy in scratch
# fold-v2/r722/tpcc). The server's Num_network_requests (a statdump beside the run: the server counts only while one
# watches) over the run, per transaction; with track_client_requests=yes the server's error log names each request, and
# the run's lines are counted by request name (track_client_requests) (that run is for the split only).
#   tpcc.sh gen                        generate the data of 10 warehouses once (load_data/*.txt)
#   tpcc.sh load <side>                createdb (4K pages) + schema + loaddb + indexes with the side's install
#   [DBSIDE=<side>] [PERF=1] tpcc.sh run <side> <round> [track]
#                                      one run (track: with track_client_requests=yes; DBSIDE: that side's database,
#                                      same disk format); no keying or think time (waitScale=0)
# Sides and installs as measure.sh (meas/inst-<side>); ports of claim r722 (1700, broker 20010). Not beside measure.sh.
set -u
WS=/home/cubrid/dev/workspace; R=$WS/.git_ignored_dir/scratch/fold-v2/r722; M=$R/meas; T=$R/tpcc; B=$T/benchmarksql
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh; BPORT=20010; O=$T/out; mkdir -p $O
side_env() {
  export CUBRID=$M/inst-$1 CUBRID_DATABASES=$T/db-${DBSIDE:-$1}; export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
  [ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
}
write_conf() { # $1 side, $2 extra line
  printf '%s\n' '[service]' 'service=server' '[common]' 'data_buffer_size=2G' 'log_buffer_size=256M' 'sort_buffer_size=8M' \
    'max_clients=100' 'cubrid_port_id=1700' 'log_max_archives=0' 'stored_procedure=no' 'error_log_size=2000000000' \
    ${2:+"$2"} > $CUBRID/conf/cubrid.conf
  { echo "[broker]"; echo "MASTER_SHM_ID=20092"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
    echo "[%tpcc]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=8"; echo "MAX_NUM_APPL_SERVER=8"
    echo "APPL_SERVER_SHM_ID=20093"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=OFF"
    echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"
    case $1 in fold*) echo "DIRECT_HANDOFF=ON";; esac; } > $CUBRID/conf/cubrid_broker.conf
}
up() {
  $CTL start tpcdb > "$O/$1.start" 2>&1 || { echo "ABORT: server start"; tail -3 "$O/$1.start"; exit 2; }
  cubrid broker start > "$O/$1.bstart" 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 "$O/$1.bstart"; exit 2; }
}
down() { cubrid broker stop > "$O/$1.bstop" 2>&1 < /dev/null; $CTL stop tpcdb > "$O/$1.stop" 2>&1; }
TABLES="warehouse district customer history orders new_order order_line item stock"
case "${1:?gen|load|run}" in
gen)
  mkdir -p $T/data && cd $T/data && $B/load/load 10 > $O/gen.out 2>&1; echo "GEN rc=$? $(du -sh $T/data/load_data | cut -f1)"
  ;;
load)
  S=${2:?side}; side_env $S; write_conf $S; DBD=$CUBRID_DATABASES/tpcdb
  [ -e "$T/pristine-$S" ] && { echo "ABORT: pristine-$S exists"; exit 2; }
  mkdir -p "$DBD" && (cd "$DBD" && cubrid createdb -F "$DBD" --db-page-size=4K --db-volume-size=4G --log-volume-size=512M -r tpcdb en_US < /dev/null > "$O/createdb-$S.out" 2>&1) || { echo "ABORT: createdb"; tail -3 "$O/createdb-$S.out"; exit 2; }
  up load-$S
  csql -u dba -i $B/load/create.sql tpcdb > "$O/create-$S.out" 2>&1
  for t in $TABLES; do
    [ -s $T/data/load_data/$t.txt ] || continue
    cubrid loaddb -l --no-statistics -d $T/data/load_data/$t.txt -t $t --CS-mode -u dba -c 10000 tpcdb > "$O/loaddb-$S-$t.out" 2>&1 < /dev/null
  done
  csql -u dba -i $B/load/index.sql tpcdb > "$O/index-$S.out" 2>&1
  csql -u dba -c "update statistics on all classes" tpcdb > /dev/null 2>&1
  echo "LOAD $S warehouses=$(csql -u dba -l -c 'select count(*) from warehouse' tpcdb 2> /dev/null | /usr/bin/grep -oE '[0-9]+' | tail -1) orders=$(csql -u dba -l -c 'select count(*) from orders' tpcdb 2> /dev/null | /usr/bin/grep -oE '[0-9]+' | tail -1)"
  down load-$S
  cp -a "$DBD" "$T/pristine-$S" && echo "PRISTINE $S $(du -sh "$T/pristine-$S" | cut -f1)"
  ;;
run)
  S=${2:?side}; N=${3:?round}; TRACK=${4:-}; TG=$S-$N${TRACK:+-track}
  side_env $S; write_conf $S ${TRACK:+track_client_requests=yes}; DBD=$CUBRID_DATABASES/tpcdb
  cp -a "$T/pristine-${DBSIDE:-$S}/." "$DBD/" || { echo "ABORT: restore"; exit 2; }
  before="load=$(cut -d' ' -f1-3 /proc/loadavg)"; up $TG
  printf '%s\n' 'driver=cubrid.jdbc.driver.CUBRIDDriver' "conn=jdbc:cubrid:localhost:$BPORT:tpcdb:::" 'user=dba' 'password=' \
    'dbPoolSize=100' 'warehouses=10' 'terminals=8' 'runTxnsPerTerminal=500' 'measureInterval=0' 'waitScale=0' 'runMins=0' 'limitTxnsPerMin=0' \
    'newOrderWeight=45' 'paymentWeight=43' 'orderStatusWeight=4' 'deliveryWeight=4' 'stockLevelWeight=4' > $O/$TG.props
  errlog_from=$(ls $CUBRID/log/server/tpcdb_*.err 2> /dev/null | tail -1); errlines=$( [ -n "$errlog_from" ] && wc -l < "$errlog_from" || echo 0)
  cubrid statdump -i 1 -c tpcdb > $O/$TG.statdump 2>&1 & SD=$!
  PF=; if [ -n "${PERF:-}" ]; then  # PERF=1: instructions:u of cub_server over the run (perf stat exact, perf record split)
    SPID=$(ps -u $USER -o pid=,args= | awk '$2 ~ /cub_server$/ && $3 == "tpcdb" {print $1}')
    perf stat -e instructions:u -p $SPID -o $O/$TG.pstat > /dev/null 2>&1 & PS=$!
    perf record ${PERFG:+-g} -e instructions:u -c 200000 -p $SPID -o $O/$TG.perf.data > $O/$TG.precord 2>&1 & PR=$!; PF=1
  fi
  sleep 2
  (cd $B/run && java -cp .:$CUBRID/jdbc/cubrid_jdbc.jar:../lib/commons-dbcp-1.4-p2.jar:../lib/commons-pool-1.6.jar:../lib/log4j-1.2.17.jar:../lib/apache-log4j-extras-1.1.jar:../dist/BenchmarkSQL-4.1.jar \
    -Dprop=$O/$TG.props jTPCC > $O/$TG.jtpcc 2>&1)
  sleep 2; kill $SD; wait $SD 2> /dev/null
  [ -n "$PF" ] && { kill -INT $PS $PR; wait $PS $PR 2> /dev/null; }
  errlog=$(ls $CUBRID/log/server/tpcdb_*.err 2> /dev/null | tail -1)
  down $TG; after="load=$(cut -d' ' -f1-3 /proc/loadavg)"
  reqs=$(/usr/bin/grep -E '^ *Num_network_requests' $O/$TG.statdump | tail -1 | /usr/bin/grep -oE '[0-9]+$')
  # measureInterval=0 leaves the per-type table at 0: every terminal runs its runTxnsPerTerminal, so count those
  txns=$(awk -F'= *' '/Terminals *=/ { split($2, w, " *, *"); n = w[2] } /Transactions per Terminal *=/ { print n * $2 }' $O/$TG.jtpcc | tail -1)
  echo "TPCC $TG txns=${txns:-?} net_requests=${reqs:-?} per_txn=$(awk -v r=${reqs:-0} -v t=${txns:-0} 'BEGIN{ if (t > 0) printf "%.2f", r / t; else print "?" }') before[$before] after[$after]"
  if [ -n "$TRACK" ] && [ -n "$errlog" ]; then
    skip=0; [ "$errlog" = "$errlog_from" ] && skip=$errlines
    tail -n +$((skip + 1)) "$errlog" | /usr/bin/grep -oE 'net_server_request\(\): request [A-Z_0-9]+' | awk '{print $3}' | sort | uniq -c | sort -rn \
      | awk -v t=${txns:-0} -v tg=$TG '{ if (t > 0) printf "TPCCREQ %s %-40s %8d  per_txn=%.2f\n", tg, $2, $1, $1 / t }'
  fi
  ;;
esac
