#!/bin/bash
# pool-probe.sh <install> <tag>: two KEEP_CONNECTION=AUTO brokers with MAX_NUM_APPL_SERVER=4 each (MIN 2) in front of
# a server with max_clients=10; an application pool of 8 JDBC connections (non-DBA user u1) behind each broker opens
# and holds its connections.  Prints how many connect, the error of the rest, and while they hold: the CAS/session
# rows of `cubrid broker status` and the server's client count (tranlist).  #672 D3: develop vs fold.
# Needs the port claim ws672 (cubrid_port_id 1706, brokers 20602/20603, shm 20692-20694); restores the confs.
set -u
INST=${1:?install}; TAG=${2:?tag}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws672/pool-$TAG; mkdir -p "$OUT/java" "$OUT/db"
DB=pool672
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
cleanup() { cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null; "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws672.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
printf 'max_clients=10\n' >> "$INST/conf/cubrid.conf"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20692
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%P1]
SERVICE                 =ON
BROKER_PORT             =20602
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =20693
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
KEEP_CONNECTION         =AUTO

[%P2]
SERVICE                 =ON
BROKER_PORT             =20603
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =20694
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
KEEP_CONNECTION         =AUTO
EOC
if [ ! -f "$OUT/db/databases.txt" ]; then
  (cd "$OUT/db" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba -c "create user u1" "$DB" > "$OUT/user.out" 2>&1 || { echo "ABORT: user"; exit 2; }
fi
javac -d "$OUT/java" $WS/tools/fold-v2/harness/r672/Pool.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start.out" || { echo "ABORT: start"; exit 2; }
cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; sleep 2
for b in 1 2; do
  java -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" Pool 127.0.0.1 2060$((b+1)) "$DB" u1 8 3 20 > "$OUT/pool$b.out" 2>&1 &
done
for i in $(seq 1 120); do [ "$(cat "$OUT"/pool*.out 2>/dev/null | grep -c HOLDING)" = 2 ] && break; sleep 1; done
cubrid broker status -f > "$OUT/broker-status.out" 2>&1 < /dev/null
cubrid tranlist "$DB" > "$OUT/tranlist.out" 2>&1 < /dev/null
wait
echo "TAG $TAG fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
for b in 1 2; do echo "pool$b: $(grep TOTAL "$OUT/pool$b.out")"; grep -h 'err=' "$OUT/pool$b.out" | sed 's/^OPEN [0-9]* //' | sort | uniq -c; done
echo "server clients (tranlist rows): $(grep -cE '^ +[0-9]+\(' "$OUT/tranlist.out")  [tranlist: $OUT/tranlist.out]"
echo "broker status rows: $(grep -cE '^ +[0-9]+ +[0-9]+ ' "$OUT/broker-status.out")"
