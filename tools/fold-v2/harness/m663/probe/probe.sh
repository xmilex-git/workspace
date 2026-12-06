#!/bin/bash
# probe.sh <install> <dbdir> <db> <tag> — map ticket #663: the plans a broker's planner picks under the four server
# confs (test_mode yes/no x the two parallel page thresholds written in cubrid.conf or not). FOLD=1 (default) uses a
# DIRECT_HANDOFF=ON broker (the planner runs in the server), FOLD=0 a CAS broker of a develop install.
# EXEC lines show the executor's side (the server's own threshold) on the small table.
# Rewrites the install's cubrid.conf and cubrid_broker.conf; restores both on exit. Output: <tag>-<case>.plan files.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; TAG="${4:?tag}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m663/probe
OUT=$HERE/out-$TAG; mkdir -p "$OUT"
BASECONF=$WS/.git_ignored_dir/conf/foldv2s0.conf
FOLD=${FOLD:-1}; PORT=36801
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$FOLD" = 0 ] && export LD_LIBRARY_PATH=$INST/lib:$INST/cci/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"; [ -f "$JAR" ] || JAR=$HOME/release/CUBRID-cas-fold-v2/jdbc/cubrid_jdbc.jar
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() { broker stop; "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
HANDOFF=""; [ "$FOLD" = 1 ] && HANDOFF="DIRECT_HANDOFF          =ON"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36890
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%P663]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =2
APPL_SERVER_SHM_ID      =36891
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
$HANDOFF
EOC
mkdir -p "$OUT/java"; javac -cp "$JAR" -d "$OUT/java" "$HERE/P663Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
jdbc() { timeout 300 java -cp "$OUT/java:$JAR" P663Jdbc "$@" 2>&1; }
first=1
for c in tm_no tm_yes tm_no_conf16 tm_yes_conf16; do
  /usr/bin/grep -v -E '^test_mode=' "$BASECONF" > "$OUT/$c.conf"
  case $c in tm_yes*) echo "test_mode=yes" >> "$OUT/$c.conf";; *) echo "test_mode=no" >> "$OUT/$c.conf";; esac
  case $c in *conf16) printf 'parallel_scan_page_threshold=16\nparallel_hash_join_page_threshold=16\n' >> "$OUT/$c.conf";; esac
  (cd $WS && CONF=$OUT/$c.conf CUBRID=$INST just conf > "$OUT/$c.conf.out" 2>&1) || { echo "ABORT: conf $c"; exit 2; }
  "$CTL" start "$DB" > "$OUT/$c.start" 2>&1 || { echo "ABORT: server start $c"; cat "$OUT/$c.start"; exit 2; }
  broker start; sleep 1
  [ $first = 1 ] && { jdbc $PORT "$DB" fixture; first=0; }
  jdbc $PORT "$DB" plan > "$OUT/$c.plan"
  cubrid paramdump -C "$DB" < /dev/null > "$OUT/$c.paramdump" 2>&1
  echo "SERVER $c: $(/usr/bin/grep -E '(test_mode|parallel_scan_page_threshold|parallel_hash_join_page_threshold)=' "$OUT/$c.paramdump" | sort -u | tr '\n' ' ')"
  echo "PLAN $c: $(wc -l < "$OUT/$c.plan") lines, $(/usr/bin/grep -c 'parallel' "$OUT/$c.plan") with 'parallel', md5 $(md5sum < "$OUT/$c.plan" | cut -c1-8)"
  jdbc $PORT "$DB" trace > "$OUT/$c.trace"
  echo "EXEC $c: small-table scan $(/usr/bin/grep -c 'parallel workers' "$OUT/$c.trace") line(s) with 'parallel workers'"
  broker stop; "$CTL" stop "$DB" > "$OUT/$c.stop" 2>&1
done
/usr/bin/grep -l -i 'assert' "$INST"/log/server/*.err 2>/dev/null | head -3
echo "FINGERPRINT: $(sha256sum "$INST"/lib/libcubrid.so.11.5 | cut -c1-12)"
