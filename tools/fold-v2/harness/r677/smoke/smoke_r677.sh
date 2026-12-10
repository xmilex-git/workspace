#!/bin/bash
# smoke_r677.sh <install> — #677 (I9): which sessions write the SQL log, and the SQL a dying server leaves.
# Rewrites the install's cubrid.conf (the r677 session conf) and cubrid_broker.conf; restores both on exit.
# Broker R677 (DIRECT_HANDOFF, KEEP_CONNECTION=ON).  Database r677 with users u1 and u2, under this directory.
# Cases: 1 SQL_LOG_USER in the conf: u1's session writes its SQL log, u2's writes none
#        2 broker_changer SQL_LOG_CLIENT_IP: an address that is not the client's writes none, 127.0.0.* writes;
#          with SQL_LOG_USER too, both must match
#        3 broker_changer <broker> <N> SQL_LOG ON turns on the session of SQL log file N; a number no session has is
#          an error; a change of another parameter keeps it; a change of the broker's SQL_LOG ends it
#        4 kill -ABRT: the crash callstack file has the statement, its bind values and its session; SQL_LOG is OFF
#        5 a real SIGSEGV (gdb moves the pc of the thread in db_sleep to 0): the same
#        6 a statement with a password in execution when the server dies is not written; another session's is
# ONLY="n m" runs a subset.  ENVX="VAR=v ..." is added to the server's environment (the memory check).
set -u
INST="${1:?install}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/r677/smoke
OUT=$HERE/out-${TAG:-$(basename "$(dirname "$INST")")}
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/r677.conf}
DB=r677; PORT=${R677_BROKER_PORT:-36511}
rm -rf "$OUT"; mkdir -p "$OUT" "$HERE/db" "$HERE/t"
export CUBRID="$INST" CUBRID_DATABASES="$HERE/db" PATH="$INST/bin:$PATH" CUBRID_TMP="$HERE/t"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
ss -ltn | /usr/bin/grep -q -E ":($PORT|1705)\b" && { echo "ABORT: port $PORT or 1705 has a listener"; exit 2; }
ulimit -c 0	# the cases kill the server: no core files
JAR="$INST/jdbc/cubrid_jdbc.jar"
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0
run() { case " ${ONLY:-$1} " in *" $1 "*) return 0;; esac; return 1; }
ok() { echo "CASE $1 PASS $2"; PASS=$((PASS+1)); }
bad() { echo "CASE $1 FAIL $2"; FAIL=$((FAIL+1)); }
broker() { cubrid broker "$@" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
SQLDIR="$INST/log/broker/sql_log"; COREDIR="$INST/log/coredump"
conf_broker() {	# $1: extra lines of the broker section
  cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36590
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R677]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =8
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =36591
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SLOW_LOG                =OFF
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
$1
EOC
}
up() {	# $1: extra lines of the broker section
  conf_broker "$1"
  /usr/bin/env ${ENVX:-} "$CTL" start "$DB" > "$OUT/start.$(date +%s%N)" 2>&1 || { echo "ABORT: server start"; exit 2; }
  broker start
  rm -f "$SQLDIR"/r677_*.sql.log "$SQLDIR"/r677_*.sql.log.bak
}
down() {	# cub_master starts a server that died again: stop until none is left
  local n=0
  broker stop
  while :; do
    "$CTL" stop "$DB" > "$OUT/stop.$(date +%s%N)" 2>&1
    [ -z "$(server_pid)" ] && break
    n=$((n+1)); [ $n -ge 20 ] && { echo "ABORT: server $(server_pid) does not stop"; break; }
    sleep 3
  done
}
cleanup() {
  down
  cp -p "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
j() { local user=$1; shift; java -cp "$OUT/java:$JAR" R677Jdbc 127.0.0.1 $PORT "$DB" "$user" "$@"; }
changer() { broker_changer "$@" < /dev/null 2>&1; }
logged() { /usr/bin/grep -l -F -- "$1" "$SQLDIR"/r677_*.sql.log 2>/dev/null | wc -l; }	# files that have the text
waitfile() { local n=0; while [ ! -e "$1" ] && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; [ -e "$1" ]; }
server_pid() { pgrep -u "$USER" -x cub_server -a | /usr/bin/grep -w "$DB" | awk '{print $1}' | head -1; }
waitdead() { local n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.2; n=$((n+1)); done; ! kill -0 "$1" 2>/dev/null; }
# A release server writes the crash callstack file at a SIGABRT a user sent and runs on (crash_handler returns
# with the default action set); the second one ends it.  An optdebug server aborts in its handler.
abrt_dead() { local n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 75 ]; do sleep 0.2; n=$((n+1)); done
  kill -0 "$1" 2>/dev/null && { echo "INFO server $1 ran on after the first SIGABRT: second sent"; kill -ABRT "$1"; }
  waitdead "$1"; }
newest_dump() { ls -t "$COREDIR"/cub_server_*.coredump 2>/dev/null | head -1; }

(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
if [ ! -d "$CUBRID_DATABASES/$DB" ]; then
  mkdir -p "$CUBRID_DATABASES/$DB" && (cd "$CUBRID_DATABASES/$DB" && cubrid createdb --db-volume-size=128M --log-volume-size=128M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba $DB -c "create user u1; create user u2;" > "$OUT/users.out" 2>&1 || { echo "ABORT: users"; exit 2; }
fi
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/R677Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
echo "install $INST libcubrid $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"

if run 1; then
  up "SQL_LOG                 =ON
SQL_LOG_USER            =u1"
  j u1 "q:SELECT 'c1-u1-marker' FROM db_root" > "$OUT/c1-u1.out" 2>&1
  j u2 "q:SELECT 'c1-u2-marker' FROM db_root" > "$OUT/c1-u2.out" 2>&1
  a=$(logged c1-u1-marker); b=$(logged c1-u2-marker)
  if [ "$a" = 1 ] && [ "$b" = 0 ] && /usr/bin/grep -q "q c1-u2-marker" "$OUT/c1-u2.out"; then ok 1 "u1 logged in $a file, u2 in $b"; else bad 1 "u1 files=$a u2 files=$b"; fi
  down
fi

if run 2; then
  up "SQL_LOG                 =ON"
  changer R677 SQL_LOG_CLIENT_IP 10.9.9.9 > "$OUT/c2-ch1.out"
  j u1 "q:SELECT 'c2-other-ip' FROM db_root" > "$OUT/c2-a.out" 2>&1
  changer R677 SQL_LOG_CLIENT_IP '127.0.0.*' > "$OUT/c2-ch2.out"
  j u1 "q:SELECT 'c2-my-ip' FROM db_root" > "$OUT/c2-b.out" 2>&1
  changer R677 SQL_LOG_USER 'dba, u1' > "$OUT/c2-ch3.out"
  j u1 "q:SELECT 'c2-and-u1' FROM db_root" > "$OUT/c2-c.out" 2>&1
  j u2 "q:SELECT 'c2-and-u2' FROM db_root" > "$OUT/c2-d.out" 2>&1
  changer R677 SQL_LOG_USER '' > "$OUT/c2-ch4.out"
  j u2 "q:SELECT 'c2-cleared-u2' FROM db_root" > "$OUT/c2-e.out" 2>&1
  r="$(logged c2-other-ip) $(logged c2-my-ip) $(logged c2-and-u1) $(logged c2-and-u2) $(logged c2-cleared-u2)"
  oks=$(cat "$OUT"/c2-ch?.out | /usr/bin/grep -c '^OK')
  if [ "$r" = "0 1 1 0 1" ] && [ "$oks" = 4 ]; then ok 2 "files other-ip/my-ip/and-u1/and-u2/cleared-u2 = $r"; else bad 2 "files = $r (want 0 1 1 0 1), changer OK $oks of 4"; fi
  down
fi

if run 3; then
  up "SQL_LOG                 =OFF"
  F="$OUT/c3"; mkdir -p "$F"
  for s in a:u1 b:u2; do
    n=${s%%:*}; u=${s##*:}
    j $u "q:SELECT 'c3-$n-0' FROM db_root" "touch:$F/$n.ready" "w:$F/go1" "q:SELECT 'c3-$n-1' FROM db_root" "touch:$F/$n.d1" \
         "w:$F/go2" "q:SELECT 'c3-$n-2' FROM db_root" "touch:$F/$n.d2" "w:$F/go3" "q:SELECT 'c3-$n-3' FROM db_root" "touch:$F/$n.d3" > "$OUT/c3-$n.out" 2>&1 &
  done
  waitfile "$F/a.ready" && waitfile "$F/b.ready" || bad 3 "sessions did not start"
  # the two sessions write r677_1.sql.log and r677_2.sql.log: which of them has which is not asked from the server
  changer R677 999 SQL_LOG ON > "$OUT/c3-noid.out"
  changer R677 "$DB:1" SQL_LOG ON > "$OUT/c3-nodb.out"	# not a number: refused as on a broker with CAS processes
  changer R677 1 SLOW_LOG ON > "$OUT/c3-slow.out"
  changer R677 1 SQL_LOG ON > "$OUT/c3-on.out"
  touch "$F/go1"; waitfile "$F/a.d1"; waitfile "$F/b.d1"
  changer R677 LONG_QUERY_TIME 30 > "$OUT/c3-other.out"
  changer R677 2 SQL_LOG ON > "$OUT/c3-on2.out"
  touch "$F/go2"; waitfile "$F/a.d2"; waitfile "$F/b.d2"
  changer R677 SQL_LOG OFF > "$OUT/c3-off.out"
  touch "$F/go3"; waitfile "$F/a.d3"; waitfile "$F/b.d3"
  wait
  ra="$(logged c3-a-0) $(logged c3-a-1) $(logged c3-a-2) $(logged c3-a-3)"; rb="$(logged c3-b-0) $(logged c3-b-1) $(logged c3-b-2) $(logged c3-b-3)"
  f1=$(/usr/bin/grep -c -E 'c3-[ab]-1' "$SQLDIR/r677_1.sql.log" 2>/dev/null); f2=$(/usr/bin/grep -c -E 'c3-[ab]-1' "$SQLDIR/r677_2.sql.log" 2>/dev/null)
  e1=$(/usr/bin/grep -c '^Invalid cas number : 999$' "$OUT/c3-noid.out"); e2=$(/usr/bin/grep -c '^Invalid cas number$' "$OUT/c3-nodb.out")
  e3=$(/usr/bin/grep -c 'Only SQL_LOG' "$OUT/c3-slow.out"); o=$(cat "$OUT/c3-on.out" "$OUT/c3-on2.out" | /usr/bin/grep -c '^OK')
  # the session of file 1 logs from the first ON, the one of file 2 from the second, neither after the broker's OFF
  if { [ "$ra/$rb" = "0 1 1 0/0 0 1 0" ] || [ "$ra/$rb" = "0 0 1 0/0 1 1 0" ]; } && [ "${f1:-0}" -ge 1 ] && [ "${f2:-0}" = 0 ] && [ "$e1$e2$e3$o" = 1112 ]; then
    ok 3 "a = $ra, b = $rb, the first ON in r677_1.sql.log only; a number no session has, <db>:<number> and SLOW_LOG refused"
  else
    bad 3 "a = $ra b = $rb (want 0 1 1 0 and 0 0 1 0), stage-1 lines file1=$f1 file2=$f2, noid=$e1 nodb=$e2 slow=$e3 on=$o"
  fi
  down
fi

SLEEPQ="pq:SELECT SLEEP(?), ?, ?, ? FROM db_root|d:60|i:4711|s:bindtext-r677|t:2026-12-09 01:02:03"
check_dump() {	# $1 case, $2 the dump taken before the kill ("" when none); prints the verdict
  local c=$1 d; d=$(newest_dump)
  if [ -z "$d" ] || [ "$d" = "$2" ]; then bad $c "no crash callstack file"; return; fi
  cp "$d" "$OUT/c$c.coredump"
  local t s u n4 ns tm idle
  t=$(/usr/bin/grep -c -F 'SQL in execution' "$d"); s=$(/usr/bin/grep -c -F 'SELECT SLEEP(?), ?, ?, ? FROM db_root' "$d")
  u=$(/usr/bin/grep -c -i -E '^session [0-9]+ tran [0-9]+ user u1 client 127\.0\.0\.1 broker R677 id [0-9]+ sql ' "$d")
  n4=$(/usr/bin/grep -c -E 'bind 2 : INT 4711' "$d"); ns=$(/usr/bin/grep -c -F 'bindtext-r677' "$d")
  tm=$(/usr/bin/grep -c -E 'bind 4 : (DATETIME|TIMESTAMP) 2026-12-9 1:2:3' "$d"); idle=$(/usr/bin/grep -c -F 'idle-marker' "$d")
  if [ "$t$s$u$n4$ns$tm$idle" = 1111110 ]; then ok $c "$(basename "$d"): statement, 3 bind values and session of u1; the idle session is not in it"; else bad $c "title=$t sql=$s session=$u int=$n4 str=$ns time=$tm idle=$idle in $d"; fi
}

if run 4; then
  up "SQL_LOG                 =OFF"
  F="$OUT/c4"; mkdir -p "$F"; before=$(newest_dump)
  j u2 "q:SELECT 'c4-idle-marker' FROM db_root" "touch:$F/b.ready" "s:600" > "$OUT/c4-b.out" 2>&1 &
  j u1 "touch:$F/a.ready" "$SLEEPQ" > "$OUT/c4-a.out" 2>&1 &
  waitfile "$F/a.ready"; waitfile "$F/b.ready"; sleep 5
  pid=$(server_pid); kill -ABRT "$pid"; abrt_dead "$pid" || bad 4 "server $pid did not die"
  pkill -u "$USER" -f "R677Jdbc 127.0.0.1 $PORT" 2>/dev/null; wait
  check_dump 4 "$before"
  down
fi

if run 5; then
  up "SQL_LOG                 =OFF"
  F="$OUT/c5"; mkdir -p "$F"; before=$(newest_dump); pid=$(server_pid)
  printf 'set pagination off\nhandle SIGUSR2 nostop noprint pass\nbreak db_sleep\necho ATTACHED\\n\ncontinue\nset $pc = 0\ncontinue\ncontinue\nquit\n' > "$F/gdb.cmd"
  gdb -p "$pid" -batch -x "$F/gdb.cmd" > "$F/gdb.out" 2>&1 &
  n=0; while ! /usr/bin/grep -q ATTACHED "$F/gdb.out" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.5; n=$((n+1)); done
  j u2 "q:SELECT 'c5-idle-marker' FROM db_root" "touch:$F/b.ready" "s:600" > "$OUT/c5-b.out" 2>&1 &
  waitfile "$F/b.ready"
  j u1 "$SLEEPQ" > "$OUT/c5-a.out" 2>&1 &
  waitdead "$pid" || bad 5 "server $pid did not die"
  pkill -u "$USER" -f "R677Jdbc 127.0.0.1 $PORT" 2>/dev/null; wait
  /usr/bin/grep -q 'SIGSEGV' "$F/gdb.out" || bad 5 "gdb saw no SIGSEGV"
  check_dump 5 "$before"
  down
fi

if run 6; then
  up "SQL_LOG                 =OFF"
  F="$OUT/c6"; mkdir -p "$F"; before=$(newest_dump); pid=$(server_pid)
  printf 'set pagination off\nhandle SIGUSR2 nostop noprint pass\nbreak au_set_password_internal\necho ATTACHED\\n\ncontinue\nsignal SIGABRT\nquit\n' > "$F/gdb.cmd"
  j u1 "touch:$F/a.ready" "$SLEEPQ" > "$OUT/c6-a.out" 2>&1 &
  waitfile "$F/a.ready"; sleep 5
  gdb -p "$pid" -batch -x "$F/gdb.cmd" > "$F/gdb.out" 2>&1 &
  n=0; while ! /usr/bin/grep -q ATTACHED "$F/gdb.out" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.5; n=$((n+1)); done
  j dba "u:ALTER USER u2 PASSWORD 'r677secret'" > "$OUT/c6-pw.out" 2>&1 &
  n=0; while ! /usr/bin/grep -q 'au_set_password_internal (' "$F/gdb.out" 2>/dev/null && [ $n -lt 600 ]; do sleep 0.5; n=$((n+1)); done
  abrt_dead "$pid" || bad 6 "server $pid did not die"
  pkill -u "$USER" -f "R677Jdbc 127.0.0.1 $PORT" 2>/dev/null; wait
  d=$(newest_dump)
  if [ -n "$d" ] && [ "$d" != "$before" ]; then
    cp "$d" "$OUT/c6.coredump"
    s=$(/usr/bin/grep -c -F 'SELECT SLEEP(?), ?, ?, ? FROM db_root' "$d"); p=$(/usr/bin/grep -c -i -E 'r677secret|ALTER USER' "$d")
    h=$(/usr/bin/grep -c 'au_set_password_internal' "$F/gdb.out")
    if [ "$s" = 1 ] && [ "$p" = 0 ] && [ "$h" -ge 1 ]; then ok 6 "$(basename "$d"): the other session's statement, no password statement"; else bad 6 "sleep=$s password-lines=$p breakpoint=$h in $d"; fi
  else
    bad 6 "no crash callstack file"
  fi
  down
  # the password the case set must not stay: the server died before the commit, check and restore
  csql -S -u dba $DB -c "ALTER USER u2 PASSWORD ''" > "$OUT/c6-restore.out" 2>&1
fi

echo "SMOKE r677 $(basename "$(dirname "$INST")") pass=$PASS fail=$FAIL"
ss -ltn | /usr/bin/grep -E ":($PORT|1705)\b" && echo "LISTENER LEFT"
exit $FAIL
