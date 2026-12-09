#!/usr/bin/env bash
# run.sh <instrumented install> <scenario: list | timeout> — records one run of the StatusRows trace
# (docs/tla/CBRD-27430-status): 18 JDBC sessions of one DIRECT_HANDOFF broker (two pages of 16), one
# 'cubrid broker status'. timeout: the server is stopped (SIGSTOP) while the broker asks, so the listing ends
# without it, and continued afterwards. Server port L_PORT (1704), broker L_BPORT (36401).
# Output: $S/trace-<scenario>/raw.log and trace.log (events.py).
set -u
inst="$1"; sc="$2"
H="$(cd "$(dirname "$0")" && pwd)"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-679
D="$S/trace-$sc"; O="$D/out"
PORT="${L_PORT:-1704}"; BPORT="${L_BPORT:-36401}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/ut$sc" CUBRID_CONF_FILE="$D/cubrid.conf"
export CUBRID_BROKER_CONF_FILE="$D/cubrid_broker.conf" CUBRID_SERVER_CTL_LOGDIR="$D/ctl"
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
JAR="$inst/jdbc/cubrid_jdbc.jar"
rm -rf "$O"; mkdir -p "$D/db/tdb" "$O" "$D/java" "$CUBRID_TMP" "$D/ctl"
cat > "$D/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36490
ADMIN_LOG_FILE          =$D/broker/cubrid_broker.log

[%WS679]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =20
MAX_NUM_APPL_SERVER     =20
APPL_SERVER_SHM_ID      =36491
LOG_DIR                 =$D/broker/sql_log
ERROR_LOG_DIR           =$D/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
javac -d "$D/java" "$H/../S679.java" > "$O/javac.txt" 2>&1 || { echo "ABORT: javac"; exit 2; }
printf '[common]\ndata_buffer_size=512M\nmax_clients=50\ncubrid_port_id=%s\n' "$PORT" > "$D/cubrid.conf"
if [ ! -f "$D/db/databases.txt" ]; then
  ( cd "$D/db/tdb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M tdb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba tdb -c "create table t679 (a int)" > "$O/setup.txt" 2>&1
fi
: > "$D/raw.log"
export CUBRID_TLA_TRACE="$D/raw.log"
"$CTL" start tdb > "$O/start.txt" 2>&1 || { echo "ABORT: start"; tail -3 "$O/start.txt"; exit 2; }
cubrid broker start < /dev/null > "$O/broker-start.txt" 2>&1; sleep 1
for i in 1 2 3 4 5 6; do for m in busy intran idle; do java -cp "$D/java:$JAR" S679 "$BPORT" tdb $m 8 > "$O/j-$m-$i.txt" 2>&1 < /dev/null & done; done
sleep 4
if [ "$sc" = timeout ]; then
  sp=""; for p in $(pgrep -u "$(id -un)" -x cub_server); do [ "$(readlink /proc/$p/exe)" = "$(readlink -f "$inst/bin/cub_server")" ] && sp=$p; done
  kill -STOP "$sp"; ( sleep 12; kill -CONT "$sp" ) &
fi
cubrid broker status -f > "$O/status.txt" 2>&1; echo "rc=$?" >> "$O/status.txt"
wait
sleep 1
cubrid broker stop < /dev/null > "$O/broker-stop.txt" 2>&1
"$CTL" stop tdb > "$O/stop.txt" 2>&1
python3 "$H/events.py" "$D/raw.log" ws679 > "$D/trace.log"
python3 "$H/events.py" "$D/raw.log" ws679 corrupt > "$D/trace-corrupt.log" 2> /dev/null || echo "no corrupt run"
echo "rows listed: $(/usr/bin/grep -c -E '_WAIT|BUSY' "$O/status.txt") raw=$(wc -l < "$D/raw.log") trace=$(wc -l < "$D/trace.log") actions: $(sed -E 's/.* a=([A-Za-z]+).*/\1/' "$D/trace.log" | sort | uniq -c | tr -s ' \n' ' ')"
