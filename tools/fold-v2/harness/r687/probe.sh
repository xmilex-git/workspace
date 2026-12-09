#!/bin/bash
# probe.sh <install> [cases...] — map ticket #687: what a statement of a session does when it is cancelled, killed,
# loses its driver, or the server stops, per statement kind. FOLD=1 (default): a DIRECT_HANDOFF broker, the
# session runs on a session thread of the server; FOLD=0: the same install's broker with CAS processes (the
# request-worker path, the baseline). Every run creates its own database under its output directory.
# Rewrites the install's cubrid.conf and cubrid_broker.conf (restored on exit). EXTRA_CONF adds a cubrid.conf line.
#   cases: <kind>:<trigger>, kind = sleep | spsleep | spspin | longq | lock | idle (in a transaction, no statement), trigger = cancel | killtran | killsql |
#          kill9 ; and stop / stopsleep (server stop under a long query / under SLEEP), names (thread names), idle (kill of an idle session)
# One line per case: "P fold=<0|1> <case> after=<ms from the trigger to the statement's end> | <END line>".
set -u
INST="${1:?install}"; shift; DB=ws687
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
H=$WS/tools/fold-v2/harness/r687
FOLD=${FOLD:-1}; BPORT=${R687_BROKER_PORT:-36001}
OUT=$WS/.git_ignored_dir/scratch/ws-687/probe/out-${TAG:-x}-f$FOLD-$(date +%s)
mkdir -p "$OUT/db/$DB" "$OUT/java" "$OUT/confbak"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
export CUBRID_TMP=/home/cubrid/.r687tmp; mkdir -p $CUBRID_TMP
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR=$(ls $INST/jdbc/cubrid_jdbc.jar $INST/jdbc/cubrid-jdbc-*[0-9].jar 2> /dev/null | head -1)
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/confbak/"
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/confbak/cubrid.conf" "$OUT/confbak/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
printf '[common]\ncubrid_port_id=1700\ndata_buffer_size=512M\nmax_clients=100\nstored_procedure=yes\nlog_max_archives=0\n' > "$OUT/probe.conf"
[ -n "${EXTRA_CONF:-}" ] && printf '%s\n' "$EXTRA_CONF" >> "$OUT/probe.conf"
(cd $WS && CONF=$OUT/probe.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
{ cat <<EOC
[broker]
MASTER_SHM_ID           =36090
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%WS687]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =36091
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
EOC
[ "$FOLD" = 1 ] && echo "DIRECT_HANDOFF          =ON"; } > "$INST/conf/cubrid_broker.conf"
javac -d "$OUT/java" "$H/R687Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
mypid() { local p; for p in $(pgrep -u "$(id -un)" -x "$1"); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/$1" ] && echo $p; done | head -1; }
ms() { echo $(( $(date +%s%N) / 1000000 )); }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=128M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }
SP=$(mypid cub_server)
csql -u dba $DB > "$OUT/schema.out" 2>&1 <<'EOS'
create table t (id int primary key, v int);
insert into t values (1,0),(2,0),(3,0);
create table d (n int);
insert into d select level from db_root connect by level <= 2000;
create or replace function r687_sleep (n int) return int as r int; begin select sleep (n) into r from db_root; return r; end;
create or replace function r687_spin (n int) return int as x int := 0; begin for i in 1..n loop x := x + 1; end loop; return x; end;
commit;
EOS
broker start; sleep 1
echo "INFO fingerprint $(sha256sum $INST/lib/libcubrid.so | cut -c1-12) fold=$FOLD server=$SP schema_errors=$(/usr/bin/grep -c ERROR "$OUT/schema.out") malloc_env_of_server=$(tr '\0' '\n' < /proc/$SP/environ | /usr/bin/grep -c -E '^MALLOC_(CHECK_|PERTURB_)=') use_system_malloc_lines=$(/usr/bin/grep -c '^use_system_malloc=yes' $INST/conf/cubrid.conf)"
sqlof() {
  case $1 in
  sleep)   echo "select /* r687 */ sleep (30) from db_root" ;;
  spsleep) echo "select /* r687 */ r687_sleep (30) from db_root" ;;
  spspin)  echo "select /* r687 */ r687_spin (${R687_SPIN:-2000000000}) from db_root" ;;
  longq)   echo "select /* r687 */ count(*) from d a, d b, d c where a.n + b.n + c.n < 0" ;;
  lock)    echo "update /* r687 */ t set v = v + 1 where id = 1" ;;
  idle)    echo "IDLE 15" ;;
  esac
}
# the transaction index of the broker session (one at a time): a session thread of the server or a CAS
SESS='driver_session|cub_cas'
tranof() { cubrid tranlist $DB 2> /dev/null | /usr/bin/grep -E "$SESS" | sed -E 's/^ *([0-9]+).*/\1/' | tail -1; }
gone() { # ms until another session gets the row the killed driver's transaction wrote (60 s at most)
  local s=$(ms)
  timeout 60 csql -u dba $DB -c "update t set v = v + 1 where id = 2" > "$O/after.out" 2>&1
  echo "$(( $(ms) - s )) ($(/usr/bin/grep -c '1 row affected' "$O/after.out") row)"
}
for CASE in ${*:-sleep:cancel spsleep:cancel spspin:cancel longq:cancel lock:cancel sleep:killtran spsleep:killtran spspin:killtran longq:killtran lock:killtran sleep:killsql spsleep:killsql longq:killsql lock:killsql spsleep:kill9 spspin:kill9 longq:kill9 names stop}; do
  kind=${CASE%%:*}; trig=${CASE##*:}; O="$OUT/$kind-$trig"; mkdir -p "$O"
  HOLD=0
  case $CASE in
  names)
    timeout 60 java -cp "$OUT/java:$JAR" R687Jdbc $BPORT $DB 0 - "$(sqlof sleep | sed 's/30/6/')" > "$O/drv.out" 2>&1 < /dev/null &
    sleep 3
    echo "P fold=$FOLD names | $(ps -L -o comm= -p $SP | sort | uniq -c | sort -rn | awk '{printf "%s x%s; ", $2, $1}')"
    wait $!
    continue ;;
  stop|stopsleep)
    timeout 120 java -cp "$OUT/java:$JAR" R687Jdbc $BPORT $DB 0 - "$(sqlof $( [ $CASE = stop ] && echo longq || echo sleep))" > "$O/drv.out" 2>&1 < /dev/null &
    J=$!; sleep 3
    s=$(ms); "$CTL" stop "$DB" > "$O/stop.out" 2>&1; e=$(( $(ms) - s ))
    wait $J
    echo "P fold=$FOLD $CASE took=${e} | $(/usr/bin/grep -E '^(RESULT|MASTER)' "$O/stop.out" | tr '\n' ' ') | $(/usr/bin/grep -E '^END' "$O/drv.out" | cut -c1-160)"
    echo "INFO stop server log: $(cat $INST/log/server/${DB}_*.err 2> /dev/null | /usr/bin/grep -c -i -E 'assert|CORE|SIGSEGV|SIGABRT') assert/crash lines; cores of pid $SP: $(find /data/core/ -name "core.*.$SP.*" 2> /dev/null | wc -l)"
    continue ;;
  esac
  if [ "$kind" = lock ]; then
    ( (echo "update t set v = v + 1 where id = 1;"; sleep 25; echo "rollback;") | csql -u dba --no-auto-commit $DB > "$O/holder.out" 2>&1 ) &
    HOLD=$!; sleep 1
  fi
  after=0; [ "$trig" = cancel ] && after=3000
  timeout 90 java -cp "$OUT/java:$JAR" R687Jdbc $BPORT $DB $after "$( [ "$trig" = kill9 -o "$kind" = idle ] && echo "update t set v = v + 1 where id = 2" || echo "set transaction lock timeout 40")" "$(sqlof $kind)" > "$O/drv.out" 2>&1 < /dev/null &
  J=$!
  case $trig in
  cancel)
    wait $J
    t=$(/usr/bin/grep -E '^CANCEL [0-9]' "$O/drv.out" | awk '{print $2}') ;;
  killtran|killsql)
    sleep 3; tr=$(tranof); t=$(ms)
    if [ "$trig" = killtran ]; then cubrid killtran -i "$tr" -f $DB > "$O/kill.out" 2>&1
    else csql -u dba $DB -c "kill transaction $tr" > "$O/kill.out" 2>&1; fi
    [ "$kind" = idle ] && echo "INFO $CASE row 2 free after $(gone) from the kill"
    wait $J ;;
  kill9)
    sleep 3; tr=$(tranof)
    JP=$(pgrep -P $J -x java | head -1); t=$(ms); kill -9 ${JP:-$J}; g=$(gone)
    wait $J 2> /dev/null
    echo "P fold=$FOLD $CASE tran=$tr row_free_after=${g} | sessions left in tranlist: $(cubrid tranlist $DB 2> /dev/null | /usr/bin/grep -c -E "$SESS")"
    [ "$HOLD" != 0 ] && wait $HOLD
    continue ;;
  esac
  end=$(/usr/bin/grep -E '^END' "$O/drv.out" | awk '{print $2}')
  [ -n "$end" ] && after=$(( end - ${t:-0} )) || after="noEND(driver $(( $(ms) - ${t:-0} )) ms after)"
  echo "P fold=$FOLD $CASE tran=${tr:-} after=$after | $(/usr/bin/grep -E '^END' "$O/drv.out" | cut -d' ' -f3- | cut -c1-150) | $(cat "$O/kill.out" 2> /dev/null | tr '\n' ' ' | cut -c1-100)"
  [ "$HOLD" != 0 ] && wait $HOLD
  sleep 1
done
echo "INFO end: server alive=$( [ -d /proc/$SP ] && echo 1 || echo 0 ) cores of pid $SP: $(find /data/core/ -name "core.*.$SP.*" 2> /dev/null | wc -l) OUT=$OUT"
