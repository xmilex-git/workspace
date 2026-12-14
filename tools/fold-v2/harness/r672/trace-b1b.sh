#!/bin/bash
# trace-b1b.sh <name> <resume|intran|probe|expire> — record one run of the #672 instrumented build for
# docs/tla/CBRD-27430-B1b (install CUBRID-cas-fold-v2-tla672) and convert it with events_b1b.py.
# The server has max_clients=10 and no DBA reserve; nine sessions of a KEEP_CONNECTION=ON broker (Hold.java, inside a
# transaction; the instrumentation logs only the AUTO broker's) hold nine normal seats, so the AUTO broker's JDBC
# clients share the last one, as the 1-slot broker of the pre-#672 runs did.
# Needs the port claim ws672 (1706, broker 20602, shm 20692/20693); restores the confs.
set -u
NAME="${1:?name}"; SC="${2:?scenario}"
WS=/home/cubrid/dev/workspace; H=$WS/tools/fold-v2/harness
INST=$HOME/optdebug/CUBRID-cas-fold-v2-tla672; DB=trace672
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
T=$WS/.git_ignored_dir/scratch/ws672/trace-b1b; mkdir -p "$T/java" "$T/db"
export CUBRID="$INST" CUBRID_DATABASES="$T/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$T/"
HOLDER=
cleanup() {
  [ -n "$HOLDER" ] && kill "$HOLDER" 2>/dev/null
  cubrid broker stop > "$T/$NAME.broker-stop.out" 2>&1 < /dev/null
  "$CTL" stop "$DB" > "$T/$NAME.stop.out" 2>&1
  cp -p "$T/cubrid.conf" "$T/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws672.conf CUBRID=$INST just conf > "$T/$NAME.conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
printf 'max_clients=10\nreserved_dba_clients=0\nsession_state_timeout=60\n' >> "$INST/conf/cubrid.conf"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20692
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%B1B]
SERVICE                 =ON
BROKER_PORT             =20602
MIN_NUM_APPL_SERVER     =1
MAX_NUM_APPL_SERVER     =1
APPL_SERVER_SHM_ID      =20693
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =AUTO

[%HOLD]
SERVICE                 =ON
BROKER_PORT             =20603
MIN_NUM_APPL_SERVER     =1
MAX_NUM_APPL_SERVER     =1
APPL_SERVER_SHM_ID      =20694
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
EOC
if ! grep -q "^$DB[[:space:]]" "$T/db/databases.txt" 2>/dev/null; then
  (cd "$T/db" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$DB" en_US.utf8 > "$T/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba -c "create table hold_t (id int primary key, v int); insert into hold_t select rownum, 0 from db_class limit 9" "$DB" > "$T/setup.out" 2>&1 || { echo "ABORT: setup"; exit 2; }
fi
javac -d "$T/java" $H/b1b/smoke/B1bJdbc.java $H/r672/Hold.java > "$T/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
"$CTL" stop "$DB" > "$T/$NAME.prestop.out" 2>&1	# a server a failed earlier run left up
: > "$T/$NAME.raw"
export CUBRID_TLATRACE_OUT=$T/$NAME.raw
"$CTL" start "$DB" > "$T/$NAME.start.out" 2>&1; grep -q '^RESULT: OK' "$T/$NAME.start.out" || { echo "ABORT: server start"; exit 2; }
broker() { BRD_DEBUG_LOG=$T/$NAME.brd.log cubrid broker "$1" < /dev/null > "$T/$NAME.broker-$1.out" 2>&1; for i in $(seq 50); do ss -ltn | grep -q ":20602 " && break; sleep 0.2; done; }
broker start; sleep 1
java -cp $T/java:$JAR Hold 127.0.0.1 20603 "$DB" dba 9 > "$T/$NAME.hold.out" 2>&1 < /dev/null & HOLDER=$!
for i in $(seq 100); do grep -q '^HELD 9' "$T/$NAME.hold.out" && break; sleep 0.2; done
grep -q '^HELD 9' "$T/$NAME.hold.out" || { echo "ABORT: holders: $(head -c 300 $T/$NAME.hold.out)"; exit 2; }
case "$SC" in
  probe)
    ADOPT=$(ls "${CUBRID_TMP:-/tmp}"/*_adopt_"$DB" | head -1)
    python3 $H/r672/probe_auto_b1b.py 20602 $DB dba "" "$ADOPT" b1b "$JAR" $T/java > $T/$NAME.out 2>&1; rc=$?
    broker stop; broker start; sleep 1
    python3 $H/r672/probe_auto_b1b.py 20602 $DB dba "" "$ADOPT" b1b "$JAR" $T/java "$(sed -n 's/^BLOB //p' $T/$NAME.out)" >> $T/$NAME.out 2>&1 || rc=1 ;;
  expire) java -cp $T/java:$JAR B1bJdbc 20602 $DB expire 135 > $T/$NAME.out 2>&1; rc=$? ;;
  *) java -cp $T/java:$JAR B1bJdbc 20602 $DB "$SC" > $T/$NAME.out 2>&1; rc=$? ;;
esac
sleep 1
echo "scenario rc=$rc $(tail -1 $T/$NAME.out | cut -c1-100)"
echo "holders: $(head -1 $T/$NAME.hold.out); refusals in the run: $(grep -c ' HRefuse' $T/$NAME.raw)"
python3 $H/r672/events_b1b.py $T/$NAME.raw $T/$NAME.log 2> $T/$NAME.consts; rc2=$?
cat $T/$NAME.consts; echo "events rc=$rc2 raw=$(wc -l < $T/$NAME.raw) log=$(wc -l < $T/$NAME.log)"
