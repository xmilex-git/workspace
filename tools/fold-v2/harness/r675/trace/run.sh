#!/bin/bash
# run.sh <name> <scenario> — record one run of the #675 instrumented build (r675/trace/instrumented.diff on the #675
# head) into <name>.raw.  Token scenarios (TokenTable, docs/tla/CBRD-27430-B4): multi nosid restart faults brokers, as
# r673/trace/run.sh; the broker traced is R675T, brokers adds R675O and a thin csql and makes every broker draw 1, 2,
# 3 ... (CUBRID_TLA_B4_TOKEN_SEQ).  Dispatch scenarios (docs/tla/CBRD-27430-isolation): iso (server A stopped, a
# connection of A, then one of B), restart (A stopped over a broker restart, then a connection of B), stall (A
# stopped past connection_timeout with a connection of A; scenario stall), full (JOB_QUEUE_SIZE=2, A stopped, three connections of A).
# Needs the port claim ws675 (cubrid_port_id 1700, brokers 20000-20099).
set -u
NAME="${1:?name}"; SC="${2:?scenario}"
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/ws675/trace
INST=$HOME/optdebug/CUBRID-cas-fold-v2-675-tla; DBDIR=$S/db; A=t675a; B=t675b
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
T=$S; H=$WS/tools/fold-v2/harness/b4/smoke; mkdir -p $T $DBDIR
mkdir -p $S/tmp
# a socket directory of its own: another session's server in the shared one would be a third database to the broker
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" CUBRID_TMP=$S/tmp
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
for d in $A $B; do grep -q "^$d[[:space:]]" "$DBDIR/databases.txt" 2>/dev/null \
  || (cd "$DBDIR" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$d" en_US.utf8 > "$T/createdb-$d.out" 2>&1) \
  || { echo "ABORT: createdb $d"; exit 2; }; done
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws675.conf CUBRID=$INST just conf > $T/$NAME.conf.out 2>&1) || { echo "ABORT: conf"; exit 2; }
case $SC in multi|nosid|brokers) MAX=2;; restart) MAX=1;; *) MAX=3;; esac
JQ=""; [ "$SC" = full ] && JQ="JOB_QUEUE_SIZE          =2"
one() { # name port max keep shm
  cat <<EOC

[%$1]
SERVICE                 =ON
BROKER_PORT             =$2
MIN_NUM_APPL_SERVER     =$3
MAX_NUM_APPL_SERVER     =$3
APPL_SERVER_SHM_ID      =$5
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
DIRECT_HANDOFF          =ON
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =$4
$JQ
EOC
}
{ printf '[broker]\nMASTER_SHM_ID           =20092\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
  one R675T 20001 $MAX ON 20093
  case $SC in brokers) one R675O 20002 3 ON 20094;; esac; } > "$INST/conf/cubrid_broker.conf"
mkdir -p $T/java; javac -d $T/java $H/B4Jdbc.java $H/B4Cancel.java $WS/tools/fold-v2/harness/r675/Conn.java || exit 2
conn() { java -cp "$T/java:$JAR" Conn "$1" 127.0.0.1 20001 "$2" dba "${3:-30}"; }
apid() { pgrep -u "$USER" -f "cub_server $A" | head -1; }
jdbc() { p=$1; d=$2; shift 2; java ${JOPT:-} -cp "$T/java:$JAR" B4Jdbc "$p" "$d" dba "" "$@" 2>&1 | sed -u -E 's/\[CAS INFO[^]]*\]//; s/,\[SESSION-[0-9]+\]//; s/ +$//'; }
mark() { echo "TLATRACE $(python3 -c 'import time; print(time.monotonic_ns())') 0 $*" >> $T/$NAME.raw; }
broker() { cubrid broker "$1" < /dev/null > "$T/$NAME.broker-$1.out" 2>&1; }
bpid() { pgrep -u "$USER" -f "cub_server $B" | head -1; }
dom() { jdbc 20001 $A "SELECT o.a, s, q FROM b4o" "CREATE TABLE b4x$1 (o b4c, s SET OF b4c)" "INSERT INTO b4x$1 (o) SELECT b4c FROM b4c" "SELECT o.a FROM b4x$1" "DROP TABLE b4x$1" "COMMIT"; }
: > $T/$NAME.raw
export CUBRID_TLATRACE_OUT=$T/$NAME.raw CUBRID_TLA_B4_BROKER=R675T
[ "$SC" = brokers ] && export CUBRID_TLA_B4_TOKEN_SEQ=1
[ "$SC" = olddomain ] && export CUBRID_TLA_B4_OLD_DOMAIN=1
[ "$SC" = nosid ] && export CUBRID_TLA_B4_NO_SID=1
"$CTL" start $A > $T/$NAME.start-a.out 2>&1 || { echo "ABORT: start $A"; exit 2; }
"$CTL" start $B > $T/$NAME.start-b.out 2>&1 || { echo "ABORT: start $B"; exit 2; }
broker start; sleep 1
{
case $SC in
multi|nosid)
  java -cp "$T/java:$JAR" B4Cancel 20001 $A $B & cp=$!
  sleep 4; JOPT=-Dct=60 jdbc 20001 $A "SELECT 1"
  wait $cp
  jdbc 20001 $A "IDS" "SELECT SLEEP(8)" > $T/$NAME.victim.out & vp=$!
  sleep 3
  tok=$(awk '$2 == "ROW" {print $3; exit}' $T/$NAME.victim.out); sid=$(awk '$2 == "ROW" {print $8; exit}' $T/$NAME.victim.out)
  python3 $H/forge_cancel.py 20001 "$tok" sid $((sid + 1000)); python3 $H/forge_cancel.py 20001 "$tok" nosid
  wait $vp; cat $T/$NAME.victim.out
  ;;
restart)
  jdbc 20001 $B "SELECT 1" "SLEEP 15" "SELECT 2" & hp=$!
  sleep 3; broker stop; broker start; sleep 1
  JOPT=-Dct=60 jdbc 20001 $A "SELECT 1"
  wait $hp
  ;;
faults)
  JOPT=-Dct=90 jdbc 20001 $B "SELECT 1" "COMMIT" "SLEEP 40" "SELECT 2" & hp=$!
  sleep 2; sp=$(bpid); kill -STOP $sp; mark XHang db=$B
  JOPT=-Dct=12 jdbc 20001 $B "SELECT 1"
  jdbc 20001 $A "SELECT 1"
  mark XUnhang db=$B; kill -CONT $sp; sleep 2
  jdbc 20001 $B "SELECT 1"
  kill -9 $sp; mark XCrash db=$B; sleep 2
  jdbc 20001 $B "SELECT 1"
  "$CTL" start $B > $T/$NAME.restart-b.out 2>&1
  jdbc 20001 $B "SELECT 1"
  wait $hp
  ;;
brokers)
  # R673O's two sessions draw 1 and 2 on A, a thin csql's session is drawn by the server; R673T then draws 1 and 2
  # (TOKEN_TAKEN each) and 3; a cancel of R673T's session by its token and session id; the others end first
  jdbc 20002 $A "SELECT 1" "SLEEP 14" > $T/$NAME.o1.out & o1=$!
  sleep 2; jdbc 20002 $A "SELECT 1" "SLEEP 10" > $T/$NAME.o2.out & o2=$!
  sleep 2; csql -u dba $A < <(sleep 8) > /dev/null 2>&1 & cs=$!
  sleep 2; jdbc 20001 $A "IDS" "SELECT SLEEP(8)" > $T/$NAME.victim.out & vp=$!
  sleep 3
  tok=$(awk '$2 == "ROW" {print $3; exit}' $T/$NAME.victim.out); sid=$(awk '$2 == "ROW" {print $8; exit}' $T/$NAME.victim.out)
  python3 $H/forge_cancel.py 20001 "$tok" sid "$sid"
  wait $vp $o1 $o2 $cs; cat $T/$NAME.victim.out
  jdbc 20001 $B "SELECT 1"
  ;;
iso)
  conn warmA $A; conn warmB $B
  sp=$(apid); kill -STOP $sp; mark XHang db=$A
  conn isoA $A > $T/$NAME.a.out 2>&1 & ap=$!
  sleep 1; conn isoB $B
  mark XUnhang db=$A; kill -CONT $sp; wait $ap; cat $T/$NAME.a.out
  ;;
drestart)
  conn warmA $A; conn warmB $B
  sp=$(apid); kill -STOP $sp; mark XHang db=$A
  broker stop; broker start; sleep 1
  conn rstB $B
  sleep 6; mark XUnhang db=$A; kill -CONT $sp; sleep 1
  conn rstA $A
  ;;
stall)
  conn warmA $A; conn warmB $B
  sp=$(apid); kill -STOP $sp; mark XHang db=$A
  conn toA $A 20
  sleep 1; mark XUnhang db=$A; kill -CONT $sp; sleep 1
  conn toA2 $A
  ;;
full)
  conn warmA $A; conn warmB $B
  sp=$(apid); kill -STOP $sp; mark XHang db=$A
  for i in 1 2 3; do conn fullA$i $A > $T/$NAME.a$i.out 2>&1 & sleep 0.4; done
  sleep 0.5; conn fullB $B
  mark XUnhang db=$A; kill -CONT $sp; wait; cat $T/$NAME.a?.out
  ;;
esac
} > $T/$NAME.out 2>&1
sleep 1
broker stop
"$CTL" stop $A > $T/$NAME.stop.out 2>&1; "$CTL" stop $B >> $T/$NAME.stop.out 2>&1
unset CUBRID_TLATRACE_OUT CUBRID_TLA_B4_OLD_DOMAIN CUBRID_TLA_B4_NO_SID CUBRID_TLA_B4_BROKER CUBRID_TLA_B4_TOKEN_SEQ
cut -c1-150 $T/$NAME.out | head -30
echo "raw=$(wc -l < $T/$NAME.raw) cores=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2-675-tla)"
