#!/bin/bash
# smoke_r678.sh <install> — #678 (I10): a statement that kills the server again and again is refused.
# Rewrites the install's cubrid.conf and cubrid_broker.conf; restores both on exit.  Broker R678 (DIRECT_HANDOFF,
# KEEP_CONNECTION=ON) on the port claim r678 (cubrid_port_id 1713, broker 21300).  Database r678 under this run's
# scratch directory; its crash block record is <db dir>/r678_crash_block.  The faults are real: gdb stops the first
# thread that enters a function and sends it to address 0, into abort (), or queues it a user's SIGABRT.
# Cases: 1 a SIGSEGV of the thread compiling a statement (client half): one line of this build (hash of its bytes);
#          it still runs; with a second line it is refused at the next boot with -1433, written to the error log once;
#          the same statement with a space more and another statement run
#        2 the thread's own abort () in the client half: one line
#        3 a SIGSEGV in the server half of a statement (xqmgr_execute_query): no line
#        4 a SIGABRT a user sends, landing on the compiling thread: no line
#        5 two lines of another build do not block; two of this build do; removing them and restarting unblocks
#        6 a fault while an execute_batch compiles: one line keyed by the whole request; with two the request is
#          refused whole (nothing inserted), its statement alone runs
# ONLY="n m" runs a subset.  MEMCHECK=1: use_system_malloc=yes and MALLOC_CHECK_=3 MALLOC_PERTURB_=165 for the server.
set -u
INST="${1:?install}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/tools/fold-v2/harness/r678
RUN=$WS/.git_ignored_dir/scratch/fold-v2/r678/smoke
OUT=$RUN/out-${TAG:-$(basename "$INST")}${MEMCHECK:+-mc}
DB=r678; PORT=1713; BPORT=21300
ENVX=""; [ "${MEMCHECK:-0}" = 1 ] && ENVX="MALLOC_CHECK_=3 MALLOC_PERTURB_=165"
rm -rf "$OUT"; mkdir -p "$OUT" "$RUN/db" "$RUN/t"
export CUBRID="$INST" CUBRID_DATABASES="$RUN/db" PATH="$INST/bin:$PATH" CUBRID_TMP="$RUN/t"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
ss -ltn | /usr/bin/grep -q -E ":($PORT|$BPORT)\b" && { echo "ABORT: port $PORT or $BPORT has a listener"; exit 2; }
ulimit -c 0	# the cases kill the server: no core files
JAR="$INST/jdbc/cubrid_jdbc.jar"
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
REC="$RUN/db/$DB/${DB}_crash_block"
PASS=0; FAIL=0
run() { case " ${ONLY:-$1} " in *" $1 "*) return 0;; esac; return 1; }
ok() { echo "CASE $1 PASS $2"; PASS=$((PASS+1)); }
bad() { echo "CASE $1 FAIL $2"; FAIL=$((FAIL+1)); }
broker() { cubrid broker "$@" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cat > "$INST/conf/cubrid.conf" <<EOC
[service]
service=server,broker
[common]
data_buffer_size=512M
log_buffer_size=64M
sort_buffer_size=2M
max_clients=100
cubrid_port_id=$PORT
db_volume_size=64M
log_volume_size=64M
log_max_archives=0
double_write_buffer_size=0
session_state_timeout=60
test_mode=yes
$([ "${MEMCHECK:-0}" = 1 ] && echo use_system_malloc=yes)
EOC
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =$((BPORT + 90))
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R678]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =$((BPORT + 91))
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
server_pid() { pgrep -u "$USER" -x cub_server -a | /usr/bin/grep -w "$DB" | awk '{print $1}' | head -1; }
up() { /usr/bin/env $ENVX "$CTL" start "$DB" > "$OUT/start.$(date +%s%N)" 2>&1 || { echo "ABORT: server start"; exit 2; }; broker start; }
down() {	# stop until no server of the database is left
  local n=0
  broker stop
  while :; do
    "$CTL" stop "$DB" > "$OUT/stop.$(date +%s%N)" 2>&1
    [ -z "$(server_pid)" ] && break
    n=$((n+1)); [ $n -ge 20 ] && { echo "ABORT: server $(server_pid) does not stop"; break; }
    sleep 3
  done
}
cleanup() { down; cp -p "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"; }
trap cleanup EXIT
j() { java -cp "$OUT/java:$JAR" R678Jdbc 127.0.0.1 $BPORT "$DB" dba "$@"; }
waitdead() { local n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; ! kill -0 "$1" 2>/dev/null; }
build_field() { cubrid_rel | sed -n 's/.*(\([^)]*\)) ([0-9]*bit \(.*\) build for.*/\1-\2/p' | head -1 | tr ' ' '_'; }
fnv() { python3 -c 'import sys
h=14695981039346656037
for c in sys.stdin.buffer.read():
    h=((h^c)*1099511628211)&0xffffffffffffffff
print("%016x"%h)'; }
framed() { python3 -c 'import sys,struct
sys.stdout.buffer.write(b"".join(struct.pack(">I",len(s)+1)+s+b"\0" for s in [a.encode() for a in sys.argv[1:]]))' "$@"; }
lines_of() { /usr/bin/grep -c -F " $1" "$REC" 2>/dev/null; }	# lines whose text holds $1
total_lines() { [ -f "$REC" ] && wc -l < "$REC" || echo 0; }
# gdb holds the first thread that enters $1, does $2 to it and detaches; $3 is gdb's output file
gdb_at() {
  gdb -batch -nx -readnever -iex "set sysroot /" -p "$(server_pid)" -ex "set pagination off" -ex "handle SIGUSR2 nostop noprint pass" \
      -ex "break $1" -ex 'echo ATTACHED\n' -ex continue -ex 'info symbol $pc' -ex "$2" -ex detach -ex quit > "$3" 2>&1 &
  local n=0; while ! /usr/bin/grep -q ATTACHED "$3" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done
}
# $1 case: $3 reaches the server while gdb holds $2's function and does what $2 says; the server dies and comes back
crash_in() {	# crash_in <case> <function> <gdb action> <j args...>
  local c=$1 fn=$2 act=$3; shift 3
  local pid; pid=$(server_pid)
  gdb_at "$fn" "$act" "$OUT/c$c.gdb"
  j "$@" > "$OUT/c$c-crash.out" 2>&1 &
  local jp=$!
  waitdead "$pid" || bad "$c" "server $pid did not die"
  kill "$jp" 2>/dev/null; wait "$jp" 2>/dev/null
  /usr/bin/grep -q "in section .text" "$OUT/c$c.gdb" || bad "$c" "gdb did not stop in $fn: $(tail -3 "$OUT/c$c.gdb" | tr '\n' ' ')"
  down; up
}
fresh() { down; : > "$REC" 2>/dev/null; up; }

if [ ! -d "$RUN/db/$DB" ]; then
  mkdir -p "$RUN/db/$DB" && (cd "$RUN/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
fi
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/R678Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
BUILD=$(build_field)
echo "install $INST libcubrid $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) build field $BUILD${MEMCHECK:+ (memcheck)}"
up

if run 1; then
  fresh
  S="SELECT 'r678-c1' FROM db_root"; H=$(printf '%s' "$S" | fnv)
  crash_in 1 db_compile_statement 'set $pc = 0' "q:$S"
  l=$(lines_of "$S"); line=$(/usr/bin/grep -F " $S" "$REC" | head -1)
  j "q:$S" > "$OUT/c1-after1.out" 2>&1
  printf '%s\n' "$line" >> "$REC"; down; up
  j "q:$S" "q:SELECT  'r678-c1' FROM db_root" "q:SELECT 'r678-c1-other' FROM db_root" > "$OUT/c1-after2.out" 2>&1
  e=$(cat "$INST"/log/server/${DB}_*.err 2>/dev/null | /usr/bin/grep -c "(hash $H) is refused: it ended the server 2 times")
  if [ "$l" = 1 ] && [ "${line%% *}" = "$BUILD" ] && [ "$(echo "$line" | cut -d' ' -f2)" = "$H" ] \
     && /usr/bin/grep -q "R: q r678-c1$" "$OUT/c1-after1.out" \
     && /usr/bin/grep -q "R: ERR -1433 .*hash $H.*$REC" "$OUT/c1-after2.out" \
     && [ "$(/usr/bin/grep -c 'R: q r678-c1$' "$OUT/c1-after2.out")" = 1 ] && /usr/bin/grep -q "R: q r678-c1-other" "$OUT/c1-after2.out" \
     && [ "$e" -ge 1 ]; then
    ok 1 "one line ($line), ran after it; second line: -1433, the spaced and the other statement ran, error log $e"
  else
    bad 1 "lines=$l line=[$line] build=$BUILD hash=$H errlog=$e after1=[$(tr '\n' ' ' < "$OUT/c1-after1.out")] after2=[$(tr '\n' ' ' < "$OUT/c1-after2.out")]"
  fi
fi

if run 2; then
  fresh
  S="SELECT 'r678-c2' FROM db_root"
  crash_in 2 db_compile_statement 'set $pc = abort' "q:$S"
  l=$(lines_of "$S")
  [ "$l" = 1 ] && ok 2 "own abort (): one line" || bad 2 "lines=$l: $(cat "$REC")"
fi

if run 3; then
  fresh
  S="SELECT 'r678-c3' FROM db_root"
  crash_in 3 xqmgr_execute_query 'set $pc = 0' "q:$S"
  t=$(total_lines)
  [ "$t" = 0 ] && ok 3 "server half: no line" || bad 3 "lines=$t: $(cat "$REC")"
fi

if run 4; then
  fresh
  S="SELECT 'r678-c4' FROM db_root"; pid=$(server_pid)
  gdb_at db_compile_statement 'queue-signal SIGABRT' "$OUT/c4.gdb"
  j "q:$S" > "$OUT/c4-a.out" 2>&1 &
  jp=$!
  n=0; while kill -0 "$jp" 2>/dev/null && kill -0 "$pid" 2>/dev/null && [ $n -lt 150 ]; do sleep 0.2; n=$((n+1)); done
  kill "$jp" 2>/dev/null; wait "$jp" 2>/dev/null
  alive=$(kill -0 "$pid" 2>/dev/null && echo ran-on || echo died)
  t=$(total_lines)
  /usr/bin/grep -q "in section .text" "$OUT/c4.gdb" || bad 4 "gdb did not stop: $(tail -3 "$OUT/c4.gdb" | tr '\n' ' ')"
  [ "$t" = 0 ] && ok 4 "a user's SIGABRT: no line (server $alive)" || bad 4 "lines=$t: $(cat "$REC")"
  down; up
fi

if run 5; then
  S="SELECT 'r678-c5' FROM db_root"; H=$(printf '%s' "$S" | fnv)
  down; printf '%s\n%s\n' "11.4.0.0001-0000000-release $H 1765000000 $S" "11.4.0.0001-0000000-release $H 1765000000 $S" > "$REC"; up
  j "q:$S" > "$OUT/c5-other.out" 2>&1
  down; printf '%s\n%s\n' "$BUILD $H 1765000000 $S" "$BUILD $H 1765000000 $S" > "$REC"; up
  j "q:$S" > "$OUT/c5-own.out" 2>&1
  down; : > "$REC"; up
  j "q:$S" > "$OUT/c5-removed.out" 2>&1
  a=$(/usr/bin/grep -c 'R: q r678-c5' "$OUT/c5-other.out"); b=$(/usr/bin/grep -c 'R: ERR -1433' "$OUT/c5-own.out"); c=$(/usr/bin/grep -c 'R: q r678-c5' "$OUT/c5-removed.out")
  [ "$a$b$c" = 111 ] && ok 5 "another build's lines: ran; this build's: -1433; removed: ran" || bad 5 "other=$a own=$b removed=$c"
fi

if run 6; then
  fresh
  j "u:CREATE TABLE r678b (a INT)" > "$OUT/c6-ddl.out" 2>&1
  B1="INSERT INTO r678b VALUES (1)"; B2="INSERT INTO r678b VALUES (2)"; H=$(framed "$B1" "$B2" | fnv)
  crash_in 6 db_compile_statement 'set $pc = 0' "batch:$B1;;$B2"
  l=$(lines_of "$B1"); line=$(/usr/bin/grep -F " $B1" "$REC" | head -1)
  printf '%s\n' "$line" >> "$REC"; down; up
  j "batch:$B1;;$B2" "q:SELECT COUNT(*) FROM r678b" "u:$B1" "q:SELECT COUNT(*) FROM r678b" > "$OUT/c6-after.out" 2>&1
  if [ "$l" = 1 ] && [ "$(echo "$line" | cut -d' ' -f2)" = "$H" ] && /usr/bin/grep -q 'R: ERR -1433' "$OUT/c6-after.out" \
     && [ "$(/usr/bin/grep '^R: q ' "$OUT/c6-after.out" | tr '\n' ' ')" = "R: q 0 R: q 1 " ]; then
    ok 6 "one line keyed by the request ($H); refused whole, the single INSERT ran"
  else
    bad 6 "lines=$l line=[$line] want hash $H after=[$(tr '\n' ' ' < "$OUT/c6-after.out")]"
  fi
  j "u:DROP TABLE r678b" > /dev/null 2>&1
fi

echo "R678_SMOKE PASS=$PASS FAIL=$FAIL"
