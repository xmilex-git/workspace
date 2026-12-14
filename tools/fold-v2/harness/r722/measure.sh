#!/bin/bash
# measure.sh — workspace #722 step 1 (D1/D2): the cost of one YCSB request on THIS host, server side only.
# Every process of the server side (cub_master, cub_server, the broker and its CAS processes) runs in the perf_event
# cgroup r722; the YCSB client stays outside. Per measured run: `perf stat -a -G r722` (instructions:u and
# context-switches, exact totals), `perf record -a -G r722 -e instructions:u -c 200000` (the split by thread name) and
# `perf trace -s -a -G r722` (system calls by thread name). Counts are divided by the run's YCSB operations.
#   measure.sh install <side> <install>        copy an install to the side's own (just install-copy: RPATH to the copy) (sides: dev, fold, fold-<tag>)
#   measure.sh load <side>                     createdb + 1M rows x 1 KB with the side's install; keeps a pristine copy
#   [DBSIDE=<side>] measure.sh run <side> <C|A|I> <threads> <ops> <round> [hold=1|0]
# Ports: claim r722 (cubrid_port_id 1700, broker 20010, shm 20092/20093). Not run beside probe-dev.sh.
set -u
WS=/home/cubrid/dev/workspace; R=$WS/.git_ignored_dir/scratch/fold-v2/r722/meas; H=$WS/tools/fold-v2/harness/r722
Y=/home/cubrid/dev/cubrid-perftools-internal/ycsb/ycsb; PERF=/home/cubrid/.nix-profile/bin/perf
CG=/sys/fs/cgroup/perf_event/r722; CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RECORDS=1000000; BPORT=20010; O=$R/out; mkdir -p $O
side_env() { # $1 = side
  DB_SIDE=${DBSIDE:-$1}  # DBSIDE=<side>: use that side's database (an install of the same disk format)
  export CUBRID=$R/inst-$1 CUBRID_DATABASES=$R/db-$DB_SIDE; export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
  [ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
  CP=$CUBRID/jdbc/cubrid_jdbc.jar; for f in $Y/lib/*.jar; do CP=$CP:$f; done
}
write_conf() { # $1 = side
  printf '%s\n' '[service]' 'service=server' '[common]' 'data_buffer_size=2G' 'log_buffer_size=256M' 'sort_buffer_size=8M' \
    'max_clients=100' 'cubrid_port_id=1700' 'log_max_archives=0' 'stored_procedure=no' 'error_log_size=2000000000' \
    > $CUBRID/conf/cubrid.conf
  { echo "[broker]"; echo "MASTER_SHM_ID=20092"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
    echo "[%ycsb]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=$BPORT"; echo "MIN_NUM_APPL_SERVER=8"; echo "MAX_NUM_APPL_SERVER=8"
    echo "APPL_SERVER_SHM_ID=20093"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=OFF"
    echo "TIME_TO_KILL=120"; echo "SESSION_TIMEOUT=300"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=ON"
    case $1 in fold*) echo "DIRECT_HANDOFF=ON";; esac; } > $CUBRID/conf/cubrid_broker.conf
}
yc() { # $1 workload file, $2 -load|-t, $3 threads, $4 url, rest: -p overrides
  java -cp "$CP" com.yahoo.ycsb.Client -db com.yahoo.ycsb.db.JdbcDBClient -P "$1" -P $Y/cubrid/cubrid.properties \
    -p db.url="$4" -p recordcount=$RECORDS -threads "$3" "${@:5}" "$2"
}
up() { # in the cgroup: what starts here (cub_master, cub_server, the broker, its CAS) inherits it
  sh -c "echo \$\$ > $CG/cgroup.procs; exec $CTL start ycsb" > "$O/$1.start" 2>&1 || { echo "ABORT: server start"; tail -3 "$O/$1.start"; exit 2; }
  sh -c "echo \$\$ > $CG/cgroup.procs; exec cubrid broker start" > "$O/$1.bstart" 2>&1 < /dev/null
  (exec 3<> /dev/tcp/127.0.0.1/$BPORT) 2> /dev/null || { echo "ABORT: broker start"; tail -3 "$O/$1.bstart"; exit 2; }
}
down() { cubrid broker stop > "$O/$1.bstop" 2>&1 < /dev/null; $CTL stop ycsb > "$O/$1.stop" 2>&1; }
load_line() { echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"; }
case "${1:?install|load|run}" in
install)
  S=${2:?side}; I=${3:?install}; [ -e $R/inst-$S ] && { echo "ABORT: inst-$S exists"; exit 2; }
  mkdir -p $R && (cd $WS && just install-copy "$I" $R/inst-$S) && echo "INSTALL $S <- $I"
  ;;
load)
  S=${2:?side}; side_env $S; write_conf $S; [ -e "$R/pristine-$S" ] && { echo "ABORT: pristine-$S exists"; exit 2; }
  DBD=$CUBRID_DATABASES/ycsb; mkdir -p "$DBD"
  (cd "$DBD" && cubrid createdb -F "$DBD" --db-volume-size=4G --log-volume-size=512M -r ycsb en_US < /dev/null > "$O/createdb-$S.out" 2>&1) || { echo "ABORT: createdb"; tail -3 "$O/createdb-$S.out"; exit 2; }
  csql -S -u dba ycsb -i $Y/cubrid/create_table.sql > "$O/create_table-$S.out" 2>&1
  up load-$S
  yc $Y/workloads/workloadc -load 8 "jdbc:cubrid:localhost:$BPORT:ycsb:dba::" > "$O/load-$S.out" 2>&1
  echo "LOAD $S $(/usr/bin/grep -E '^\[INSERT\], (Operations|Return)' "$O/load-$S.out" | tr '\n' ' ')"
  down load-$S
  cp -a "$DBD" "$R/pristine-$S" && echo "PRISTINE $S $(du -sh "$R/pristine-$S" | cut -f1)"
  ;;
run)
  S=${2:?side}; W=${3:?C|A|I}; TH=${4:?threads}; OPS=${5:?ops}; N=${6:?round}; HOLD=${7:-1}
  T=$S-$W-t$TH-h$HOLD-$N; side_env $S; write_conf $S; DBD=$CUBRID_DATABASES/ycsb
  URL="jdbc:cubrid:localhost:$BPORT:ycsb:dba::"; [ "$HOLD" = 0 ] && URL="$URL?hold_cursor=false"
  case $W in
    C) WF=$Y/workloads/workloadc; WARM=(-p operationcount=5000); MEAS=(-p operationcount=$OPS);;
    A) WF=$Y/workloads/workloada; WARM=(-p operationcount=5000); MEAS=(-p operationcount=$OPS);;
    I) WF=$Y/workloads/workloada; WARM=(-p readproportion=0 -p updateproportion=0 -p insertproportion=1 -p insertstart=$((RECORDS + 500000)) -p operationcount=5000)
       MEAS=(-p readproportion=0 -p updateproportion=0 -p insertproportion=1 -p insertstart=$RECORDS -p operationcount=$OPS);;
    *) exit 2;;
  esac
  [ "$W" = C ] || cp -a "$R/pristine-$DB_SIDE/." "$DBD/" || { echo "ABORT: restore"; exit 2; }
  before=$(load_line); up $T
  yc $WF -t 1 "$URL" "${WARM[@]}" > "$O/$T.warm" 2>&1
  sudo -n $PERF stat -a -e instructions:u,context-switches -G r722,r722 -x, -o "$O/$T.stat" & P1=$!
  sudo -n $PERF record -q -a -e instructions:u -c 200000 -G r722 -o "$O/$T.perf.data" > /dev/null 2>&1 & P2=$!
  sudo -n $PERF trace -s -a -G r722 -o "$O/$T.trace" > /dev/null 2>&1 & P3=$!
  sudo -n $PERF record -q -a -e context-switches -c 1 -G r722 -o "$O/$T.cs.data" > /dev/null 2>&1 & P4=$!
  sleep 2
  yc $WF -t $TH "$URL" "${MEAS[@]}" > "$O/$T.ycsb" 2>&1
  sleep 1
  for p in $P1 $P2 $P3 $P4; do sudo -n kill -INT $(ps -o pid= --ppid $p) 2> /dev/null; done; wait $P1 $P2 $P3 $P4
  down $T; after=$(load_line)
  sudo -n $PERF report -i "$O/$T.perf.data" --stdio --sort comm -n 2> /dev/null > "$O/$T.comm"
  sudo -n $PERF report -i "$O/$T.cs.data" --stdio --sort comm -n 2> /dev/null > "$O/$T.cscomm"
  sudo -n chown cubrid "$O/$T".* 2> /dev/null
  python3 -I $H/measure_parse.py "$O/$T" "$T" "before[$before] after[$after]"
  ;;
esac
