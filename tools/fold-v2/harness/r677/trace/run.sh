#!/bin/bash
# run.sh <instrumented install> — record the TLATRACE runs of docs/tla/CBRD-27430-I9 (MAP.md "Trace validation"):
#   units.raw  one broker, two sessions: a change for a log number no session has, a change for
#              session 1, a change of
#              another parameter, a change of the broker's SQL_LOG
#   crash.raw  two sessions: session 1 executes a password statement and then a statement that sleeps, session 2
#              is idle; the server is sent SIGABRT
# Uses the smoke's database (smoke/db) and port block; restores the install's conf on exit.
set -u
INST="${1:?install}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
R=$WS/.git_ignored_dir/scratch/fold-v2/r677
HERE=$R/trace; OUT=$HERE/out; DB=r677; PORT=${R677_BROKER_PORT:-36511}
rm -rf "$OUT"; mkdir -p "$OUT" "$R/smoke/t"
export CUBRID="$INST" CUBRID_DATABASES="$R/smoke/db" PATH="$INST/bin:$PATH" CUBRID_TMP="$R/smoke/t"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
ss -ltn | /usr/bin/grep -q -E ":($PORT|1705)\b" && { echo "ABORT: port $PORT or 1705 has a listener"; exit 2; }
ulimit -c 0
JAR="$INST/jdbc/cubrid_jdbc.jar"
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
(cd $WS && CONF=$WS/.git_ignored_dir/conf/r677.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36590
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R677]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =8
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =36591
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SLOW_LOG                =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
server_pid() { pgrep -u "$USER" -x cub_server -a | /usr/bin/grep -w "$DB" | awk '{print $1}' | head -1; }
up() { "$CTL" start "$DB" > "$OUT/start.$1" 2>&1 || { echo "ABORT: server start"; exit 2; }; cubrid broker start < /dev/null > "$OUT/broker-start.$1" 2>&1; }
down() {
  local n=0
  cubrid broker stop < /dev/null > "$OUT/broker-stop.$(date +%s%N)" 2>&1
  while :; do
    "$CTL" stop "$DB" > "$OUT/stop.$(date +%s%N)" 2>&1
    [ -z "$(server_pid)" ] && break
    n=$((n+1)); [ $n -ge 20 ] && break
    sleep 3
  done
}
cleanup() { down; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$R/smoke/R677Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
j() { local user=$1; shift; java -cp "$OUT/java:$JAR" R677Jdbc 127.0.0.1 $PORT "$DB" "$user" "$@"; }
waitfile() { local n=0; while [ ! -e "$1" ] && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; [ -e "$1" ]; }
echo "install $INST libcubrid $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"

# ---- units
export CUBRID_TLATRACE_OUT="$OUT/units.raw"; : > "$CUBRID_TLATRACE_OUT"
F="$OUT/u"; mkdir -p "$F"
up units
j u1 "q:SELECT 'a0' FROM db_root" "touch:$F/a.ready" "w:$F/go1" "q:SELECT 'a1' FROM db_root" "touch:$F/a.d1" \
     "w:$F/go2" "q:SELECT 'a2' FROM db_root" "touch:$F/a.d2" "w:$F/go3" "q:SELECT 'a3' FROM db_root" "touch:$F/a.d3" > "$OUT/u-a.out" 2>&1 &
waitfile "$F/a.ready"
broker_changer R677 999 SQL_LOG ON > "$OUT/u-noid.out" 2>&1
sida=$(/usr/bin/grep ' SLogin ' "$CUBRID_TLATRACE_OUT" | head -1 | /usr/bin/grep -o 'sid=[0-9]*' | cut -d= -f2)
broker_changer R677 "$sida" SQL_LOG ON > "$OUT/u-on.out" 2>&1
touch "$F/go1"; waitfile "$F/a.d1"
j u2 "q:SELECT 'b0' FROM db_root" "touch:$F/b.ready" "w:$F/go2" "q:SELECT 'b2' FROM db_root" "touch:$F/b.d2" \
     "w:$F/go3" "q:SELECT 'b3' FROM db_root" "touch:$F/b.d3" > "$OUT/u-b.out" 2>&1 &
waitfile "$F/b.ready"
broker_changer R677 LONG_QUERY_TIME 30 > "$OUT/u-other.out" 2>&1
touch "$F/go2"; waitfile "$F/a.d2"; waitfile "$F/b.d2"
broker_changer R677 SQL_LOG ON > "$OUT/u-sql.out" 2>&1
touch "$F/go3"; waitfile "$F/a.d3"; waitfile "$F/b.d3"
wait
sleep 1
down
echo "units: log number $sida, $(/usr/bin/grep -c TLATRACE "$OUT/units.raw") events; changer: $(cat "$OUT"/u-noid.out "$OUT"/u-on.out "$OUT"/u-other.out "$OUT"/u-sql.out | tr '\n' '|')"

# ---- crash
export CUBRID_TLATRACE_OUT="$OUT/crash.raw"; : > "$CUBRID_TLATRACE_OUT"
F="$OUT/c"; mkdir -p "$F"
up crash
j dba "u:ALTER USER u2 PASSWORD ''" "touch:$F/a.ready" "pq:SELECT SLEEP(?), ? FROM db_root|d:60|i:4711" > "$OUT/c-a.out" 2>&1 &
waitfile "$F/a.ready"
j u2 "q:SELECT 'c-idle' FROM db_root" "touch:$F/b.ready" "s:600" > "$OUT/c-b.out" 2>&1 &
waitfile "$F/b.ready"; sleep 5
pid=$(server_pid); kill -ABRT "$pid"
n=0; while kill -0 "$pid" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.2; n=$((n+1)); done
pkill -u "$USER" -f "R677Jdbc 127.0.0.1 $PORT" 2>/dev/null; wait
down
echo "crash: $(/usr/bin/grep -c TLATRACE "$OUT/crash.raw") events, $(/usr/bin/grep -c ' KCopy ' "$OUT/crash.raw") copies"
