#!/bin/bash
# run.sh <instrumented install> <raw trace file> — #678 (I10) trace run for docs/tla/CBRD-27430-I10/CrashBlockTrace.tla.
# The install is an optdebug build of a scratch worktree with trace/instrument.py applied.  Port claim r678t
# (cubrid_port_id 1715, broker 21500).  The record starts empty and the server down; the scenario covers Boot, Start
# (refused and not), Enter, Exit, Finish, Fault, Write (a line and none), Reset, Return, Kill, Delete:
#   boot; S1 runs; S1's compile faults (client half) twice, each followed by a boot; S1 is refused, S2 runs; S2's
#   execution faults (server half); boot; kill -9; S1's lines removed; boot; S1 runs; the server stops (a Kill).
# The script writes Kill and Delete itself (seq = now in microseconds, after every event of the process it ends).
set -u
INST="${1:?install}"; RAW="${2:?raw trace file}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/tools/fold-v2/harness/r678
RUN=$WS/.git_ignored_dir/scratch/fold-v2/r678/trace
OUT=$RUN/out
DB=r678t; PORT=1715; BPORT=21500
rm -rf "$OUT" "$RUN/db"; mkdir -p "$OUT" "$RUN/db" "$RUN/t"
: > "$RAW"
export CUBRID="$INST" CUBRID_DATABASES="$RUN/db" PATH="$INST/bin:$PATH" CUBRID_TMP="$RUN/t" CUBRID_TLA_TRACE_FILE="$RAW"
ss -ltn | /usr/bin/grep -q -E ":($PORT|$BPORT)\b" && { echo "ABORT: port $PORT or $BPORT has a listener"; exit 2; }
ulimit -c 0
JAR="$INST/jdbc/cubrid_jdbc.jar"
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
REC="$RUN/db/$DB/${DB}_crash_block"
cat > "$INST/conf/cubrid.conf" <<EOC
[service]
service=server,broker
[common]
data_buffer_size=512M
log_buffer_size=64M
max_clients=100
cubrid_port_id=$PORT
db_volume_size=64M
log_volume_size=64M
log_max_archives=0
double_write_buffer_size=0
test_mode=yes
EOC
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =$((BPORT + 90))
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R678T]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =2
APPL_SERVER_SHM_ID      =$((BPORT + 91))
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
server_pid() { pgrep -u "$USER" -x cub_server -a | /usr/bin/grep -w "$DB" | awk '{print $1}' | head -1; }
broker() { cubrid broker "$@" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
up() { "$CTL" start "$DB" > "$OUT/start.$(date +%s%N)" 2>&1 || { echo "ABORT: server start"; exit 2; }; broker start; }
event() { echo "TLATRACE seq=$(( $(date +%s%N) / 1000 )) $*" >> "$RAW"; }
stop_server() { broker stop; "$CTL" stop "$DB" > "$OUT/stop.$(date +%s%N)" 2>&1; }
cleanup() { broker stop; [ -n "$(server_pid)" ] && "$CTL" stop "$DB" > /dev/null 2>&1; cp -p "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
j() { java -cp "$OUT/java:$JAR" R678Jdbc 127.0.0.1 $BPORT "$DB" dba "$@"; }
waitdead() { local n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; ! kill -0 "$1" 2>/dev/null; }
crash_in() {	# crash_in <name> <function> <j args...>: the server dies of a SIGSEGV of the thread in <function>
  local name=$1 fn=$2; shift 2
  local pid; pid=$(server_pid)
  gdb -batch -nx -readnever -iex "set sysroot /" -p "$pid" -ex "set pagination off" -ex "handle SIGUSR2 nostop noprint pass" \
      -ex "break $fn" -ex 'echo ATTACHED\n' -ex continue -ex 'info symbol $pc' -ex 'set $pc = 0' -ex detach -ex quit > "$OUT/$name.gdb" 2>&1 &
  local n=0; while ! /usr/bin/grep -q ATTACHED "$OUT/$name.gdb" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done
  j "$@" > "$OUT/$name.out" 2>&1 &
  local jp=$!
  waitdead "$pid" || { echo "ABORT: $name: server $pid did not die"; exit 2; }
  kill "$jp" 2>/dev/null; wait "$jp" 2>/dev/null; wait
  # cub_master starts a server that died again (a Boot of the trace); start one only when it does not
  n=0; while [ -z "$(server_pid)" ] && [ $n -lt 150 ]; do sleep 0.2; n=$((n+1)); done
  [ -z "$(server_pid)" ] && { "$CTL" start "$DB" > "$OUT/start.$(date +%s%N)" 2>&1 || { echo "ABORT: server start"; exit 2; }; }
  n=0; until cubrid server status 2>/dev/null | /usr/bin/grep -q "Server $DB "; do sleep 0.2; n=$((n+1)); [ $n -ge 300 ] && break; done
  sleep 2
}
hash_of() { printf '%s' "$1" | python3 -c 'import sys
h=14695981039346656037
for c in sys.stdin.buffer.read():
    h=((h^c)*1099511628211)&0xffffffffffffffff
print("%016x"%h)'; }

mkdir -p "$RUN/db/$DB" && (cd "$RUN/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
: > "$RAW"	# createdb runs no fold session; the run starts here
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/R678Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
S1="SELECT 'r678t-s1' FROM db_root"; S2="SELECT 'r678t-s2' FROM db_root"

up
j "q:$S1" > "$OUT/s1-first.out" 2>&1
crash_in c1 db_compile_statement "q:$S1"
crash_in c2 db_compile_statement "q:$S1"
j "q:$S1" "q:$S2" > "$OUT/refused.out" 2>&1
crash_in c3 xqmgr_execute_query "q:$S2"
pid=$(server_pid); kill -9 "$pid"; waitdead "$pid"; event "a=Kill p=0"; broker stop
/usr/bin/grep -v -F " $(hash_of "$S1") " "$REC" > "$OUT/rec.kept"; cp "$OUT/rec.kept" "$REC"; event "a=Delete p=0 s=$(hash_of "$S1")"
up
j "q:$S1" > "$OUT/s1-unblocked.out" 2>&1
stop_server; event "a=Kill p=0"
echo "events $(/usr/bin/grep -c TLATRACE "$RAW") lines in record $(wc -l < "$REC")"
/usr/bin/grep -h '^R: ' "$OUT"/s1-first.out "$OUT"/refused.out "$OUT"/s1-unblocked.out
