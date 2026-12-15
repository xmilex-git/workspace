#!/bin/bash
# mem-probe.sh <install> <tag> <scenario> [extra]: #676 I8 smoke on one database behind one DIRECT_HANDOFF broker.
#   psize        PSIZE of a session row in broker status
#   soft-auto    APPL_SERVER_MAX_SIZE small, KEEP_CONNECTION=AUTO: reclaim through the yield, @v kept, no client error
#   soft-on      the same with KEEP_CONNECTION=ON: the session ends at the reclaim (until #689), @v lost
#   hard         APPL_SERVER_MAX_SIZE_HARD_LIMIT small: -1433, rollback, next statement runs, @v kept
#   refuse       max_server_memory_size below the booted server's RSS: non-DBA connect refused (-1434), DBA runs
#   hold         the limit crossed while a non-DBA session holds a transaction: execute -1434, commit OK
#   startup      max_server_memory_size below data_buffer_size + log_buffer_size: the server does not start
#   a8           test_fold_wire's 16383-deep expression under the default APPL_SERVER_MAX_SIZE_HARD_LIMIT (1G)
#   yield        a broker reset yields two idle AUTO sessions: one is claimed warm by its next statement, the other's
#                client leaves and the session control daemon expires it (session_state_timeout=60, up to 130 s)
# TRACE=1: the install is an instrumented trace build; its TLATRACE events go to $OUT/trace.raw, converted into
#          $OUT/trace.log (docs/tla/CBRD-27430-I8/traces/events.py)
# Port claim ws676s1 (cubrid_port_id 1702, broker 20200, shm 20290-20291). Restores the install's confs.
set -u
INST=${1:?install}; TAG=${2:?tag}; SC=${3:?scenario}; EXTRA=${4:-}
[ "${MEMCHECK:-0}" = 1 ] && TAG=$TAG-mc
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws676/mem-$TAG-$SC; mkdir -p "$OUT/java" "$OUT/db" "$OUT/sql_log" "$OUT/error_log"
cd "$OUT" || exit 2	# csql and cubrid write csql.err/csql.access into the cwd: never the repo root
DB=mem676
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
cleanup() { cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null; "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws676s1.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
KEEP=AUTO; MAXSZ=0; HARD=1G
# MEMCHECK=1: the memory check (AGENTS.md): system malloc in the server, glibc checks in the server and the tools
if [ "${MEMCHECK:-0}" = 1 ]; then
  printf 'use_system_malloc=yes\n' >> "$INST/conf/cubrid.conf"
  export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
fi
case $SC in
  soft-auto) MAXSZ=${EXTRA:-3M} ;;
  soft-on) MAXSZ=${EXTRA:-3M}; KEEP=ON ;;
  hard) HARD=${EXTRA:-8M} ;;
  refuse|startup) printf 'data_buffer_size=64M\nlog_buffer_size=4M\n' >> "$INST/conf/cubrid.conf" ;;
  hold) printf 'data_buffer_size=256M\nlog_buffer_size=4M\n' >> "$INST/conf/cubrid.conf" ;;
  yield) printf 'session_state_timeout=60\n' >> "$INST/conf/cubrid.conf" ;;
esac
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20290
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%M676]
SERVICE                 =ON
BROKER_PORT             =20200
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =20291
LOG_DIR                 =$OUT/sql_log
ERROR_LOG_DIR           =$OUT/error_log
KEEP_CONNECTION         =$KEEP
APPL_SERVER_MAX_SIZE    =$MAXSZ
APPL_SERVER_MAX_SIZE_HARD_LIMIT =$HARD
SQL_LOG                 =ON
EOC
if [ ! -f "$OUT/db/databases.txt" ]; then
  (cd "$OUT/db" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba -c "create user u1; create table t676 (id int primary key, v varchar(20)); grant all on t676 to u1; insert into t676 select rownum, 'r' from db_class a, db_class b limit 2000;" "$DB" > "$OUT/schema.out" 2>&1 || { echo "ABORT: schema"; exit 2; }
fi
javac -d "$OUT/java" $WS/tools/fold-v2/harness/r676/Mem676.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
J="java -cp $OUT/java:$INST/jdbc/cubrid_jdbc.jar Mem676 127.0.0.1 20200 $DB"
start_all() {
  "$CTL" start "$DB" > "$OUT/start.out" 2>&1
  grep -q '^RESULT: OK' "$OUT/start.out" || return 1
  cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; sleep 2
}
rss_mb() { awk '/VmRSS/{r=$2}/VmSwap/{s=$2}END{print int((r+s)/1024)}' /proc/$(pgrep -u "$USER" -f "cub_server $DB\$" | head -1)/status; }
if [ "${TRACE:-0}" = 1 ]; then
  : > "$OUT/trace.raw"
  export CUBRID_TLA_TRACE_I8="$OUT/trace.raw"
  trap 'cleanup; python3 -I $WS/docs/tla/CBRD-27430-I8/traces/events.py "$OUT/trace.raw" "$OUT/trace.log"' EXIT
fi
echo "TAG $TAG scenario $SC memcheck ${MEMCHECK:-0} fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
case $SC in
  startup)
    printf 'max_server_memory_size=32M\n' >> "$INST/conf/cubrid.conf"
    if start_all; then echo "RESULT startup: server started (WRONG)"; else echo "RESULT startup: refused"; grep -h -m2 'max_server_memory_size\|839' "$OUT/start.out" "$INST"/log/server/${DB}_*.err 2>/dev/null | tail -2; fi ;;
  refuse)
    printf 'max_server_memory_size=72M\n' >> "$INST/conf/cubrid.conf"
    start_all || { echo "ABORT: start"; exit 2; }; sleep 2
    echo "server rss ${rss_mb:-} $(rss_mb)M"
    echo "-- u1:"; $J u1 refuse 2>&1 | grep STEP
    echo "-- dba:"; $J dba refuse 2>&1 | grep STEP ;;
  hold)
    start_all || { echo "ABORT: start"; exit 2; }; sleep 2
    # RSS after a start moves by tens of MB from one start to the next: restart until it sits 8-60M under the limit,
    # which the buffer pages the growth below touches can cross
    BOOT=$(rss_mb); NOW=$BOOT
    for k in 1 2 3 4 5 6; do
      LIM=$((NOW + 30))
      "$CTL" stop "$DB" > "$OUT/stop$k.out" 2>&1; cubrid broker stop > /dev/null 2>&1 < /dev/null
      sed -i '/^max_server_memory_size=/d' "$INST/conf/cubrid.conf"
      printf 'max_server_memory_size=%dM\n' $LIM >> "$INST/conf/cubrid.conf"
      start_all || { echo "ABORT: start$k"; exit 2; }; sleep 2
      NOW=$(rss_mb)
      [ "$NOW" -lt $((LIM - 8)) ] && [ "$NOW" -gt $((LIM - 60)) ] && break
    done
    echo "boot rss ${BOOT}M, limit ${LIM}M, now ${NOW}M after $k restarts"
    rm -f "$OUT/go"; $J u1 hold "$OUT/go" > "$OUT/hold.out" 2>&1 &
    HP=$!
    for i in $(seq 1 100); do grep -q holding "$OUT/hold.out" && break; sleep 0.2; done
    csql -u dba -c "drop table if exists big676; create table big676 (a int, b char(2000));" "$DB" > "$OUT/grow.out" 2>&1
    # the buffer pages the inserts touch raise RSS; grow until the sampler (1 s) sees it over the limit
    for i in $(seq 1 12); do
      [ "$(rss_mb)" -gt "$LIM" ] && break
      csql -u dba -c "insert into big676 select rownum, 'x' from db_class a, db_class b, db_class c limit 100000;" "$DB" >> "$OUT/grow.out" 2>&1
    done
    sleep 2; echo "after growth rss $(rss_mb)M"
    touch "$OUT/go"; wait $HP; grep STEP "$OUT/hold.out"
    # the commit after the refusal kept the row inserted before it
    csql -u dba -l -c "select count(*) from t676 where id = 900002" "$DB" > "$OUT/committed.out" 2>&1
    echo "STEP committed_row $(grep -o 'count(\*) *: *[0-9]*' "$OUT/committed.out" | grep -o '[0-9]*$')" ;;
  yield)
    start_all || { echo "ABORT: start"; exit 2; }
    rm -f "$OUT/go"
    $J u1 idle "$OUT/go" > "$OUT/idle.out" 2>&1 & IP=$!
    $J dba abandon "$OUT/go" > "$OUT/abandon.out" 2>&1 & AP=$!
    for i in $(seq 1 100); do grep -q ready "$OUT/idle.out" && grep -q ready "$OUT/abandon.out" && break; sleep 0.2; done
    cubrid broker reset m676 > "$OUT/reset.out" 2>&1 < /dev/null; sleep 2
    touch "$OUT/go"; wait $IP $AP
    grep -h STEP "$OUT/idle.out" "$OUT/abandon.out"
    for i in $(seq 1 130); do grep -q 'a=Expire' "$OUT/trace.raw" 2>/dev/null && break; sleep 1; done
    echo "STEP expired $(grep -c 'a=Expire' "$OUT/trace.raw" 2>/dev/null)" ;;
  a8)
    # the a8 statement of unit_tests/fold test_fold_wire (16383 nested 1+) under the default hard limit (1G)
    start_all || { echo "ABORT: start"; exit 2; }
    python3 -I -c "print('SELECT ' + '1+'*16383 + '1')" > "$OUT/a8.sql"
    $J u1 sqlfile "$OUT/a8.sql" 2>&1 | grep STEP | cut -c1-200
    for p in $(pgrep -u "$USER" -x cub_cas) $(pgrep -u "$USER" -f "cub_server $DB\$"); do
      [ "$(readlink /proc/$p/exe | cut -c1-${#INST})" = "$INST" ] && echo "STEP peak $(cat /proc/$p/comm) $(grep VmHWM /proc/$p/status | tr -s ' ')"
    done
    echo "STEP after $($J u1 psize 2>&1 | grep 'STEP connect')"
    grep -h -i 'hard limit\|HAS EXCEEDED' "$OUT"/sql_log/* "$INST"/log/broker/*.log 2>/dev/null | tail -3 ;;
  *)
    start_all || { echo "ABORT: start"; exit 2; }
    ARG5=""; [ "$SC" = hard ] && ARG5=${IN_LIST:-20000}	# 200000 overflows the session thread stack in the parser walk (#731)
    $J u1 ${SC%%-*} $ARG5 > "$OUT/client.out" 2>&1 &
    CP=$!
    if [ "$SC" = psize ]; then sleep 3; cubrid broker status -b > /dev/null 2>&1 < /dev/null; cubrid broker status > "$OUT/status.out" 2>&1 < /dev/null; sed -n '1,30p' "$OUT/status.out" | grep -E 'PSIZE|^ +[0-9]+ ' ; fi
    wait $CP; grep STEP "$OUT/client.out" | grep -v '^STEP prepare[0-9]' ; grep -c '^STEP prepare[0-9]' "$OUT/client.out" | sed 's/^/prepare errors listed: /'
    echo "-- sql log memory lines:"; grep -rh 'CAS MEMORY USAGE\|session renewed' "$OUT/sql_log/" 2>/dev/null | sed 's/^.*\(CAS MEMORY\)/\1/' | sort | uniq -c | head ;;
esac
