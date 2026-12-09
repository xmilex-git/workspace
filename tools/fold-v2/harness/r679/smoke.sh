#!/usr/bin/env bash
# smoke.sh <install> <tag> — map ticket #679: 'cubrid broker status [-f]' shows the sessions of a DIRECT_HANDOFF
# broker as it showed the CASes (state, times, the running SQL), also of a server whose max_clients seats are all
# taken; there is no SHOW SESSION STATUS.
#   server L_PORT (1702), DIRECT_HANDOFF broker L_BPORT (36201), shm ids 36290/36291.
# Memory check: L_EXTRA_CONF=use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165.
# Prints one line per check and "SMOKE679 FAIL=<n>".
set -u
inst="$1"; tag="$2"
H="$(cd "$(dirname "$0")" && pwd)"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-679
D="$S/l-$tag"
PORT="${L_PORT:-1702}"; BPORT="${L_BPORT:-36201}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/u$tag" CUBRID_CONF_FILE="$D/cubrid.conf"
export CUBRID_BROKER_CONF_FILE="$D/cubrid_broker.conf" CUBRID_SERVER_CTL_LOGDIR="$D/ctl"
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
JAR="$inst/jdbc/cubrid_jdbc.jar"
fail=0
ck() { if /usr/bin/grep -q -E -- "$3" "$2"; then echo "ok   $1"; else echo "FAIL $1 (no /$3/ in $2)"; fail=$((fail + 1)); fi; }
no() { if /usr/bin/grep -q -E -- "$3" "$2"; then echo "FAIL $1 (has /$3/ in $2)"; fail=$((fail + 1)); else echo "ok   $1"; fi; }
broker() { cubrid broker "$1" < /dev/null > "$D/broker-$1.log" 2>&1; }
conf() { printf '[common]\ndata_buffer_size=512M\nmax_clients=%s\ncubrid_port_id=%s\n%s\n' "$1" "$PORT" "${L_EXTRA_CONF:-}" > "$D/cubrid.conf"; }

rm -rf "$D/out"; mkdir -p "$D/db/sdb" "$D/out" "$D/java" "$CUBRID_TMP" "$D/ctl"
O="$D/out"
cat > "$D/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36290
ADMIN_LOG_FILE          =$D/broker/cubrid_broker.log

[%WS679]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =20
MAX_NUM_APPL_SERVER     =20
APPL_SERVER_SHM_ID      =36291
LOG_DIR                 =$D/broker/sql_log
ERROR_LOG_DIR           =$D/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
javac -d "$D/java" "$H/S679.java" > "$O/javac.txt" 2>&1 || { echo "ABORT: javac"; exit 2; }
conf 50
if [ ! -f "$D/db/databases.txt" ]; then
  ( cd "$D/db/sdb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M sdb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "ABORT: createdb"; tail -5 "$D/createdb.log"; exit 2; }
fi
cubrid_rel | /usr/bin/grep CUBRID > "$O/rel.txt"

# 1. states: a running, an in-transaction and an idle driver session
"$CTL" start sdb > "$O/start1.txt" 2>&1 || { echo "ABORT: start"; tail -3 "$O/start1.txt"; exit 2; }
broker start; sleep 1
csql -u dba sdb@localhost -c "create table if not exists t679 (a int)" > "$O/setup.txt" 2>&1
for m in busy intran idle; do java -cp "$D/java:$JAR" S679 "$BPORT" sdb $m 6 > "$O/j-$m.txt" 2>&1 < /dev/null & done
sleep 3
cubrid broker status > "$O/status.txt" 2>&1; echo "rc=$?" >> "$O/status.txt"
cubrid broker status -f > "$O/status-f.txt" 2>&1; echo "rc=$?" >> "$O/status-f.txt"
csql -u dba sdb@localhost -c "show session status" > "$O/show.txt" 2>&1; echo "rc=$?" >> "$O/show.txt"
wait
sleep 1
cubrid broker status -f > "$O/status-f-after.txt" 2>&1; echo "rc=$?" >> "$O/status-f-after.txt"
broker stop
"$CTL" stop sdb > "$O/stop1.txt" 2>&1

T="[0-9]{4}/[0-9]{2}/[0-9]{2} [0-9:]{8}"
ck "status: rc"                        "$O/status.txt" "^rc=0"
ck "status: develop's header"          "$O/status.txt" "^        ID   PID                  QPS        LQS   PSIZE STATUS       $"
ck "status: SQL line of the running session" "$O/status.txt" "^SQL: execute select /\* jbusy679 \*/ sleep\(6\)$"
ck "status -f: rc"                     "$O/status-f.txt" "^rc=0"
ck "status -f: develop's header"       "$O/status-f.txt" "^        ID   PID                  QPS        LQS   PSIZE STATUS          LAST ACCESS TIME               DB             HOST   LAST CONNECT TIME       CLIENT IP      CLIENT VERSION    SQL_LOG_MODE   TRANSACTION STIME  #CONNECT  #RESTART $"
ck "status -f: BUSY row"               "$O/status-f.txt" "^ +[0-9]+ +[0-9]+ +[0-9]+ +[0-9]+ +0 BUSY +$T +sdb +localhost +$T +127\.0\.0\.1 +[0-9.]+ +- +$T +1 +0 $"
ck "status -f: CLIENT_WAIT row" "$O/status-f.txt" "^ +[0-9]+ +[0-9]+ +[0-9]+ +[0-9]+ +0 CLIENT_WAIT +$T +sdb +localhost +$T +127\.0\.0\.1 +[0-9.]+ +- +$T +1 +0 $"
ck "status -f: CLOSE_WAIT row keeps the last transaction's time" "$O/status-f.txt" "^ +[0-9]+ +[0-9]+ +[0-9]+ +[0-9]+ +0 CLOSE_WAIT +$T +sdb +localhost +$T +127\.0\.0\.1 +[0-9.]+ +- +$T +1 +0 $"
n=$(/usr/bin/grep -c -E "^SQL: " "$O/status-f.txt")
[ "$n" -eq 3 ] && echo "ok   status -f: a SQL line under each of the 3 rows" || { echo "FAIL status -f: $n SQL lines, want 3"; fail=$((fail + 1)); }
n=$(/usr/bin/grep -c -E "^SQL: $" "$O/status-f.txt")
[ "$n" -eq 2 ] && echo "ok   status -f: empty SQL line under the 2 waiting rows" || { echo "FAIL status -f: $n empty SQL lines, want 2"; fail=$((fail + 1)); }
no "status: no fold-only summary line" "$O/status-f.txt" "ACCEPTED|HANDOFFS|SLOTS"
for m in busy intran idle; do ck "jdbc $m ends ok" "$O/j-$m.txt" "^$m ok"; done
ck "after: rc"                         "$O/status-f-after.txt" "^rc=0"
no "after: no row left"                "$O/status-f-after.txt" "BUSY|_WAIT|^SQL:"
ck "after: header still printed"       "$O/status-f-after.txt" "PSIZE STATUS"
ck "show session status is gone"       "$O/show.txt" "Syntax error"

# 2. every max_clients seat taken by this broker's sessions: csql is refused, broker status lists the sessions
conf 10
"$CTL" start sdb > "$O/start2.txt" 2>&1 || { echo "ABORT: start2"; tail -3 "$O/start2.txt"; exit 2; }
broker start; sleep 1
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do java -cp "$D/java:$JAR" S679 "$BPORT" sdb idle 8 > "$O/full-$i.txt" 2>&1 < /dev/null & done
sleep 4
csql -u dba sdb@localhost -c "select 1" > "$O/full-csql.txt" 2>&1; echo "rc=$?" >> "$O/full-csql.txt"
cubrid broker status -f > "$O/full-status.txt" 2>&1; echo "rc=$?" >> "$O/full-status.txt"
wait
broker stop
"$CTL" stop sdb > "$O/stop2.txt" 2>&1
ck "full: csql is refused"             "$O/full-csql.txt" "^rc=1"
ck "full: broker status rc"            "$O/full-status.txt" "^rc=0"
n=$(/usr/bin/grep -c -E " CLOSE_WAIT " "$O/full-status.txt")
[ "$n" -eq 10 ] && echo "ok   full: 10 sessions listed" || { echo "FAIL full: $n sessions listed, want 10"; fail=$((fail + 1)); }
n=$(cat "$O"/full-[0-9]*.txt | /usr/bin/grep -c "^idle ok")
[ "$n" -eq 10 ] && echo "ok   full: 10 of 12 connections got a seat" || { echo "FAIL full: $n connections got a seat, want 10"; fail=$((fail + 1)); }

# 3. hygiene
l=$(ss -ltn | /usr/bin/grep -c -E ":($PORT|$BPORT) ")
[ "$l" -eq 0 ] && echo "ok   no listener left" || { echo "FAIL $l listeners left"; fail=$((fail + 1)); }
c=$(find "$D" -name 'core*' -type f 2>/dev/null | wc -l)
[ "$c" -eq 0 ] && echo "ok   no core" || { echo "FAIL $c core files"; fail=$((fail + 1)); }
echo "INFO $(cat "$O/rel.txt") libcubrid $(sha256sum "$inst/lib/libcubrid.so.11.5" | cut -c1-12)"
echo "SMOKE679 FAIL=$fail"
