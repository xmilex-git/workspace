#!/usr/bin/env bash
# probe_status.sh <install> <tag> [fold] — 'cubrid broker status' (plain, -f, -b) of a broker with a running, an
# in-transaction and an idle JDBC connection. With "fold" the broker is DIRECT_HANDOFF. Output: $S/l-<tag>/out/.
set -u
inst="$1"; tag="$2"; fold="${3:-}"
H="$(cd "$(dirname "$0")" && pwd)"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-679
D="$S/l-$tag"
PORT="${L_PORT:-1702}"; BPORT="${L_BPORT:-36201}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/u$tag" CUBRID_CONF_FILE="$D/cubrid.conf"
export CUBRID_BROKER_CONF_FILE="$D/cubrid_broker.conf" CUBRID_SERVER_CTL_LOGDIR="$D/ctl"
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
JAR="$inst/jdbc/cubrid_jdbc.jar"
broker() { cubrid broker "$1" < /dev/null > "$D/broker-$1.log" 2>&1; }
rm -rf "$D/out"; mkdir -p "$D/db/sdb" "$D/out" "$D/java" "$CUBRID_TMP" "$D/ctl"
O="$D/out"
cat > "$D/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36290
ADMIN_LOG_FILE          =$D/broker/cubrid_broker.log

[%WS679]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =5
MAX_NUM_APPL_SERVER     =5
APPL_SERVER_SHM_ID      =36291
LOG_DIR                 =$D/broker/sql_log
ERROR_LOG_DIR           =$D/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
EOC
[ "$fold" = fold ] && echo "DIRECT_HANDOFF          =ON" >> "$D/cubrid_broker.conf"
javac -d "$D/java" "$H/S679.java" > "$O/javac.txt" 2>&1 || { echo "ABORT: javac"; exit 2; }
printf '[common]\ndata_buffer_size=512M\nmax_clients=50\ncubrid_port_id=%s\n' "$PORT" > "$D/cubrid.conf"
if [ ! -f "$D/db/databases.txt" ]; then
  ( cd "$D/db/sdb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M sdb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "ABORT: createdb"; tail -5 "$D/createdb.log"; exit 2; }
fi
"$CTL" start sdb > "$O/start1.txt" 2>&1 || { echo "ABORT: start"; tail -3 "$O/start1.txt"; exit 2; }
broker start; sleep 1
csql -u dba sdb@localhost -c "create table if not exists t679 (a int)" > "$O/setup.txt" 2>&1
cubrid broker status -f > "$O/status-f-before.txt" 2>&1
for m in busy intran idle; do java -cp "$D/java:$JAR" S679 "$BPORT" sdb $m 6 > "$O/j-$m.txt" 2>&1 < /dev/null & done
sleep 3
cubrid broker status > "$O/status.txt" 2>&1; echo "rc=$?" >> "$O/status.txt"
cubrid broker status -f > "$O/status-f.txt" 2>&1; echo "rc=$?" >> "$O/status-f.txt"
cubrid broker status -b > "$O/status-b.txt" 2>&1; echo "rc=$?" >> "$O/status-b.txt"
cubrid broker status -b -f > "$O/status-bf.txt" 2>&1
wait
sleep 1
cubrid broker status -f > "$O/status-f-after.txt" 2>&1
broker stop
"$CTL" stop sdb | tail -1
echo "$(cubrid_rel | /usr/bin/grep CUBRID)"
