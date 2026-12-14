#!/bin/bash
# busy-probe.sh <install> <tag>: one KEEP_CONNECTION=AUTO broker with MAX_NUM_APPL_SERVER=2 (develop: 2 CAS; the fold:
# max_clients=2 decides) and a server with max_clients=MAXC (default 10): the case where every session is in a transaction and one more
# connection comes (HOLD holders, default 2; the fold needs HOLD=MAXC since max_clients is at least 10): B1 no connectTimeout in the URL, never released (capped by timeout 200); B2 connectTimeout=10;
# B3 released after 5 s; B4 connectTimeout=0 (the driver waits for ever), never released. Prints the EXTRA line of each (#672 new D1: does a new connection wait, and how long).
# Needs the port claim ws672 (1706, broker 20602, shm 20692/20693); restores the confs.
set -u
INST=${1:?install}; TAG=${2:?tag}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws672/busy-$TAG; mkdir -p "$OUT/java" "$OUT/db"
DB=busy672
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
cleanup() { cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null; "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws672.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
printf 'max_clients=%s\n' "${MAXC:-10}" >> "$INST/conf/cubrid.conf"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20692
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%B1]
SERVICE                 =ON
BROKER_PORT             =20602
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =2
APPL_SERVER_SHM_ID      =20693
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
KEEP_CONNECTION         =AUTO
EOC
if [ ! -f "$OUT/db/databases.txt" ]; then
  (cd "$OUT/db" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba -c "create user u1; create table t (id int primary key, v int); insert into t values (1,0),(2,0),(3,0); grant all on t to u1" "$DB" > "$OUT/user.out" 2>&1 || { echo "ABORT: setup"; exit 2; }
fi
javac -d "$OUT/java" $WS/tools/fold-v2/harness/r672/Busy.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start.out" || { echo "ABORT: start"; exit 2; }
cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; sleep 2
J="java -cp $OUT/java:$INST/jdbc/cubrid_jdbc.jar Busy 127.0.0.1 20602 $DB u1"
timeout 200 $J ${HOLD:-2} "" 0 > "$OUT/b1.out" 2>&1; echo "B1 (no connectTimeout, never released): $(grep -E '^EXTRA' "$OUT/b1.out" || echo 'no EXTRA line within 200 s (timeout killed it)')"
timeout 200 $J ${HOLD:-2} "?connectTimeout=10" 0 > "$OUT/b2.out" 2>&1; echo "B2 (connectTimeout=10): $(grep -E '^EXTRA' "$OUT/b2.out")"
timeout 200 $J ${HOLD:-2} "" 5 > "$OUT/b3.out" 2>&1; echo "B3 (released after 5 s): $(grep -E '^EXTRA' "$OUT/b3.out")"
timeout 200 $J ${HOLD:-2} "?connectTimeout=0" 0 > "$OUT/b4.out" 2>&1; echo "B4 (connectTimeout=0, never released): $(grep -E '^EXTRA' "$OUT/b4.out" || echo 'no EXTRA line within 200 s (timeout killed it)')"
echo "TAG $TAG fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
