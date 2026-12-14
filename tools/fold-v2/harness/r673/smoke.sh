#!/bin/bash
# #673 smoke: a session's token is drawn at random (1..2^31-1, no thread of the server), a cancel of one client's
# session of two databases behind one broker finds that session, and a cancel with the right token and another
# session id is refused; two brokers in front of one server hand over sessions of distinct tokens.
# Usage: smoke.sh <install> <engine worktree> [ENVX="VAR=v ..." for the server; USE_SYSTEM_MALLOC=1: the memory check]
# Needs the port claim r673s (cubrid_port_id 1707, brokers 20700-20799). Prints one CASE line per check and RESULT: OK|FAILED.
set -u
INST="${1:?install}"; WT="${2:?engine worktree}"
WS=/home/cubrid/dev/workspace
H=$WS/tools/fold-v2/harness
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws673/smoke-$(basename "$INST")${USE_SYSTEM_MALLOC:+-memcheck}
DBDIR=$OUT/db; A=r673a; B=r673b; BPORT=20700
mkdir -p "$DBDIR" "$OUT/java"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
cp -p "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cp -p "$INST/conf/cubrid_broker.conf" "$OUT/cubrid_broker.conf.bak"
cleanup() {
  cubrid broker stop < /dev/null > "$OUT/broker-stop.out" 2>&1
  "$CTL" stop "$A" > "$OUT/stop-a.out" 2>&1
  "$CTL" stop "$B" > "$OUT/stop-b.out" 2>&1
  cp -p "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"
  cp -p "$OUT/cubrid_broker.conf.bak" "$INST/conf/cubrid_broker.conf"
}
trap cleanup EXIT
touch "$OUT/run.mark"
(cd $WS && CONF=$WS/.git_ignored_dir/conf/r673s.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
[ -n "${USE_SYSTEM_MALLOC:-}" ] && printf 'use_system_malloc=yes\n' >> "$INST/conf/cubrid.conf"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20790
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R673]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =8
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =20791
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON

[%R673B]
SERVICE                 =ON
BROKER_PORT             =$((BPORT + 2))
MIN_NUM_APPL_SERVER     =8
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =20793
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
for d in $A $B; do
  if ! grep -q "^$d[[:space:]]" "$DBDIR/databases.txt" 2>/dev/null; then
    (cd "$DBDIR" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$d" en_US.utf8 > "$OUT/createdb-$d.out" 2>&1) \
      || { echo "ABORT: createdb $d"; exit 2; }
  fi
  eval "/usr/bin/env ${ENVX:-} $CTL start $d" > "$OUT/start-$d.out" 2>&1 || { echo "ABORT: server start $d"; tail -5 "$OUT/start-$d.out"; exit 2; }
done
cubrid broker start < /dev/null > "$OUT/broker-start.out" 2>&1 || { echo "ABORT: broker start"; cat "$OUT/broker-start.out"; exit 2; }
javac -cp "$JAR" -d "$OUT/java" "$H/r673/S673.java" "$WT/unit_tests/fold/java/TwoDatabaseCancel.java" || { echo "ABORT: javac"; exit 2; }
J() { java -cp "$OUT/java:$JAR" "$@"; }
SPID=$(pgrep -u "$USER" -x cub_server -a | awk -v d="$A" '$NF == d || $3 == d {print $1; exit}')
[ -n "$SPID" ] || { echo "ABORT: no cub_server pid of $A"; exit 2; }

fail=0
ok() { echo "CASE $1: OK${2:+ ($2)}"; }
bad() { echo "CASE $1: FAILED ($2)"; fail=1; }

# 1. tokens of 8 live sessions: in 1..2^31-1, distinct, none a thread of the server (read while they are held)
J S673 tokens $BPORT $A 8 6 > "$OUT/tokens.out" 2>&1 &
jp=$!
for t in $(seq 1 100); do grep -q HELD "$OUT/tokens.out" && break; sleep 0.1; done
toks=$(awk '/^TOKEN/ {print $2}' "$OUT/tokens.out")
threads=$(ls /proc/$SPID/task | wc -l)
intask=0; for k in $toks; do [ -e /proc/$SPID/task/$k ] && intask=$((intask + 1)); done
wait $jp
n=$(echo "$toks" | grep -c .); nd=$(echo "$toks" | sort -u | grep -c .)
inr=$(echo "$toks" | awk '$1 >= 1 && $1 <= 2147483647' | grep -c .)
echo "INFO tokens: $(echo $toks)"
[ "$n" = 8 ] && [ "$nd" = 8 ] && [ "$inr" = 8 ] && [ "$intask" = 0 ] \
  && ok tokens "8 distinct, in range, 0 of them among the server's $threads thread ids" \
  || bad tokens "n=$n distinct=$nd inrange=$inr thread_ids=$intask"

# 2. one client, a session of each database, the cancel of A's statement: A cancelled early, B runs to its end
J TwoDatabaseCancel $BPORT $A $B > "$OUT/twodb.out" 2>&1
grep -q '^A cancelled early' "$OUT/twodb.out" && grep -q '^B completed late' "$OUT/twodb.out" \
  && ok two-db-cancel "$(grep TOKENS "$OUT/twodb.out")" || bad two-db-cancel "$(tr '\n' ' ' < "$OUT/twodb.out")"

# 3. the session's token with another session id (a QC without a port): refused, the statement runs to its end
J S673 sleep $BPORT $A 4 > "$OUT/forge.out" 2>&1 &
jp=$!
for t in $(seq 1 100); do grep -q '^TOKEN' "$OUT/forge.out" && break; sleep 0.1; done
sleep 1
tk=$(awk '/^TOKEN/ {print $2}' "$OUT/forge.out")
python3 -I "$H/b4/smoke/forge_cancel.py" $BPORT "$tk" sid 2147483632 > "$OUT/forge-reply.out" 2>&1
wait $jp
grep -q '^STMT completed' "$OUT/forge.out" && ! grep -q '^REPLY 0$' "$OUT/forge-reply.out" \
  && ok forged-sid-refused "$(cat "$OUT/forge-reply.out")" || bad forged-sid-refused "$(tr '\n' ' ' < "$OUT/forge.out") $(cat "$OUT/forge-reply.out")"

# 4. two brokers in front of one server: 6 sessions through each at once, 12 distinct tokens
J S673 tokens $BPORT $A 6 4 > "$OUT/two-a.out" 2>&1 & p1=$!
J S673 tokens $((BPORT + 2)) $A 6 4 > "$OUT/two-b.out" 2>&1 & p2=$!
wait $p1 $p2
toks=$(awk '/^TOKEN/ {print $2}' "$OUT/two-a.out" "$OUT/two-b.out")
n=$(echo "$toks" | grep -c .); nd=$(echo "$toks" | sort -u | grep -c .)
[ "$n" = 12 ] && [ "$nd" = 12 ] && ok two-brokers "12 sessions, 12 distinct tokens" || bad two-brokers "n=$n distinct=$nd"

# the server logs and cores of this run
logs=$(find "$INST/log/server" \( -name "${A}_*.err" -o -name "${B}_*.err" \) -newer "$OUT/run.mark")
al=$(cat $logs /dev/null | grep -c -i 'assert')
cores=$(find /data/core "$INST" -maxdepth 3 -name 'core*' -newer "$OUT/run.mark" 2>/dev/null | grep -c .)
[ "$al" = 0 ] && [ "$cores" = 0 ] && ok server-log "$(echo $logs | wc -w) logs, 0 assert lines, 0 cores" \
  || bad server-log "assert lines=$al cores=$cores"
[ $fail -eq 0 ] && echo "RESULT: OK" || echo "RESULT: FAILED"
