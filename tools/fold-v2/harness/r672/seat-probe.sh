#!/bin/bash
# seat-probe.sh <install> <tag>: #672 resolution checks on a server whose max_clients=10 normal seats are all held by
# sessions inside a transaction (Busy.java holders, user u1), reserved_dba_clients left at its default 3:
#   S1 a DBA connects at once (the DBA reserve);
#   S2 a connection to another database of the same broker connects at once (per-database wait lists);
#   S3 a non-DBA waits (its login in the reserve sends it back to the broker), gets in when the holders end after 5 s;
#      the server's and the broker's descriptor counts and the broker's session count are back to their baseline;
#   S4 kill -9 of the broker while a returned connection waits: the server stays up, its descriptors back to baseline;
#   S5 kill -9 of the server while a connection waits: the broker turns the waiter away, its descriptors back to baseline.
# Needs the port claim ws672 (1706, broker 20602, shm 20692/20693); restores the confs.
set -u
INST=${1:?install}; TAG=${2:?tag}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws672/seat-$TAG; mkdir -p "$OUT/java" "$OUT/db"
A=seat672a; B=seat672b
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
cleanup() {
  cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null
  "$CTL" stop "$A" > "$OUT/stop-a.out" 2>&1; "$CTL" stop "$B" > "$OUT/stop-b.out" 2>&1
  cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws672.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
printf 'max_clients=10\n' >> "$INST/conf/cubrid.conf"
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
for D in $A $B; do
  if ! grep -q "^$D[[:space:]]" "$OUT/db/databases.txt" 2>/dev/null; then
    (cd "$OUT/db" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$D" en_US.utf8 > "$OUT/createdb-$D.out" 2>&1) || { echo "ABORT: createdb $D"; exit 2; }
    csql -S -u dba -c "create user u1; create table t (id int primary key, v int); insert into t values (1,0),(2,0),(3,0); grant all on t to u1" "$D" > "$OUT/user-$D.out" 2>&1 || { echo "ABORT: setup $D"; exit 2; }
  fi
done
javac -d "$OUT/java" $WS/tools/fold-v2/harness/r672/Busy.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
start_all() {
  "$CTL" start "$A" > "$OUT/start-a.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start-a.out" || { echo "ABORT: start $A"; exit 2; }
  "$CTL" start "$B" > "$OUT/start-b.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start-b.out" || { echo "ABORT: start $B"; exit 2; }
  BRD_DEBUG_LOG=$OUT/brd.log cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null
  for i in $(seq 50); do ss -ltn | grep -q ":20602 " && break; sleep 0.2; done; sleep 1
}
# pids by executable and database argument: other sessions run their own brokers and servers
server_pid() { for p in $(pgrep -u "$(id -u)" -x cub_server); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/cub_server" ] && tr '\0' ' ' < /proc/$p/cmdline | grep -qw "$1" && echo $p; done | head -1; }
broker_pid() { for p in $(pgrep -u "$(id -u)" -x cub_broker); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/cub_broker" ] && echo $p; done | head -1; }
fds() { ls /proc/$1/fd 2>/dev/null | wc -l; ls -l /proc/$1/fd 2>/dev/null | awk '{print $NF}' | sed 's/:\[[0-9]*\]/:[]/' | sort > "$OUT/fd-$1-$(date +%s%N)"; }
fddiff() { local f=($(ls -t "$OUT"/fd-$1-* | head -2)); diff "${f[1]}" "${f[0]}" | grep "^[<>]" | tr "\n" " "; }
J="java -cp $OUT/java:$INST/jdbc/cubrid_jdbc.jar Busy 127.0.0.1 20602 $A u1"
start_all
timeout 120 $J 10 "" 0 dba > "$OUT/s1.out" 2>&1; echo "S1 (DBA, server full): $(grep -E '^EXTRA' "$OUT/s1.out")"
timeout 120 $J 10 "" 0 u1 $B > "$OUT/s2.out" 2>&1; echo "S2 (other database, server A full): $(grep -E '^EXTRA' "$OUT/s2.out")"
sleep 2; SP=$(server_pid $A); BP=$(broker_pid); S0=$(fds $SP); B0=$(fds $BP)
timeout 120 $J 10 "" 5 > "$OUT/s3.out" 2>&1 & JP=$!
if [ -n "${STACKS:-}" ]; then
  sleep 12
  timeout 60 gdb -p "$BP" -batch -ex 'thread apply all bt 12' > "$OUT/s3-broker-bt.txt" 2>&1 < /dev/null
  timeout 60 gdb -p "$SP" -batch -ex 'thread apply all bt 12' > "$OUT/s3-server-bt.txt" 2>&1 < /dev/null
fi
wait $JP; echo "S3 (non-DBA waits, released after 5 s): $(grep -E '^EXTRA' "$OUT/s3.out")"
sleep 3; echo "S3 descriptors: server $S0 -> $(fds $SP) [$(fddiff $SP)], broker $B0 -> $(fds $BP) [$(fddiff $BP)]; waits logged: $(grep -h 'waits for a seat' $INST/log/broker/sql_log/b1_*.sql.log 2>/dev/null | wc -l)"
cubrid broker status -b > "$OUT/s3-status.out" 2>&1 < /dev/null; sed -n '1,8p' "$OUT/s3-status.out" | grep -i b1 | head -2 | sed 's/^/S3 status: /'
timeout 60 $J 10 "?connectTimeout=0" 0 > "$OUT/s4.out" 2>&1 & JP=$!
sleep 4; kill -9 "$BP"; sleep 1; kill $JP 2>/dev/null; wait $JP 2>/dev/null; sleep 3
echo "S4 (kill -9 broker while waiting): server alive=$(kill -0 $SP 2>/dev/null && echo yes || echo no), descriptors $S0 -> $(fds $SP); csql: $(csql -u dba -c 'select count(*) from t' $A 2>&1 | grep -cE '^ +3')"
cubrid broker stop > /dev/null 2>&1 < /dev/null; cubrid broker start > "$OUT/broker-start2.out" 2>&1 < /dev/null; for i in $(seq 50); do ss -ltn | grep -q ":20602 " && break; sleep 0.2; done; sleep 1; BP=$(broker_pid)
# the first dispatch after the restart dials every listening server (RESYNC): the baseline is taken after it
timeout 60 $J 0 "" 0 > "$OUT/s5-warm.out" 2>&1; B0=$(fds $BP)
timeout 60 $J 10 "?connectTimeout=0" 0 > "$OUT/s5.out" 2>&1 & JP=$!
sleep 4; kill -9 "$SP"; sleep 3
echo "S5 (kill -9 server while waiting): $(grep -E '^EXTRA' "$OUT/s5.out" || echo 'no EXTRA yet'); broker descriptors $B0 -> $(fds $BP) [$(fddiff $BP)]"
kill $JP 2>/dev/null; wait $JP 2>/dev/null
echo "TAG $TAG fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
