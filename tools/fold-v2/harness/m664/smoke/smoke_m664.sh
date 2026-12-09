#!/bin/bash
# smoke_m664.sh <install> <dbdir> <db> — the merge of develop 7ccb5bc867 (map ticket #664): the statement cache of
# CBRD-28482 in a fold session, through DIRECT_HANDOFF=ON brokers. FOLD=0 runs the same on a develop install through
# CAS brokers (the baseline). Rewrites the install's cubrid.conf and cubrid_broker.conf; restores both on exit.
# Brokers: M664 (MAX_CACHED_STMT_COUNT default), M664OFF (=0), M664AUTO (one slot, KEEP_CONNECTION=AUTO).
# Cases: 1 N prepares of one text in one session: the server's plan cache lookups are under half of those with the cache
#          off (MAX_CACHED_STMT_COUNT=0: the broker's value reaches the session)
#        2 another session's ALTER between the prepares: the next prepare describes the new columns
#        3 two sessions prepare the same text at once, one runs DDL in between: both answer right
#        4 a session with kept compilations yields its slot and resumes on another thread: answers and its session
#          variable are the same (FOLD=1 only: the store is per session thread)
# OBS lines carry what a develop CAS run must agree with.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m664/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
FOLD=${FOLD:-1}; N=${N:-600}
PORT=36801; PORT_OFF=36802; PORT_AUTO=36803
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"; [ -f "$JAR" ] || JAR=$HOME/release/CUBRID-cas-fold-v2/jdbc/cubrid_jdbc.jar
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0
ok() { echo "CASE $1 PASS $2"; PASS=$((PASS+1)); }
bad() { echo "CASE $1 FAIL $2"; FAIL=$((FAIL+1)); }
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
HANDOFF=""; [ "$FOLD" = 1 ] && HANDOFF="DIRECT_HANDOFF          =ON"
sect() { # name port shm min keep extra
  cat <<EOC

[%$1]
SERVICE                 =ON
BROKER_PORT             =$2
MIN_NUM_APPL_SERVER     =$4
MAX_NUM_APPL_SERVER     =$4
APPL_SERVER_SHM_ID      =$3
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =$5
$HANDOFF
$6
EOC
}
{ printf '[broker]\nMASTER_SHM_ID           =36890\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
  sect M664 $PORT 36891 2 ON ""; sect M664OFF $PORT_OFF 36892 2 ON "MAX_CACHED_STMT_COUNT   =0"; sect M664AUTO $PORT_AUTO 36893 1 AUTO ""; } > "$INST/conf/cubrid_broker.conf"
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/M664Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
jdbc() { timeout 300 java -cp "$OUT/java:$JAR" M664Jdbc "$@" 2>&1; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
csql -u dba "$DB" -c "DROP TABLE IF EXISTS m664t; DROP TABLE IF EXISTS m664d; CREATE TABLE m664t (a INT); INSERT INTO m664t VALUES (0), (1), (2); CREATE TABLE m664d (a INT); INSERT INTO m664d VALUES (1), (2)" > "$OUT/fixture.out" 2>&1 || { echo "ABORT: fixture"; cat "$OUT/fixture.out"; exit 2; }
broker start; sleep 1
# the server counts only while a statdump watches: one runs beside each loop, cumulative, every second
watched() { # out-name port -> the loop's line; the lookups it added in $OUT/<name>.lookups
  cubrid statdump -i 1 -c "$DB" < /dev/null > "$OUT/$1.statdump" 2>&1 & sp=$!
  sleep 2; jdbc $2 "$DB" loop $N | tail -1; sleep 3; kill $sp 2> /dev/null; wait $sp 2> /dev/null
  awk '$1 == "Num_plan_cache_lookup" { v = $3 } END { print v + 0 }' "$OUT/$1.statdump" > "$OUT/$1.lookups"
}
a=$(watched c1-on $PORT); b=$(watched c1-off $PORT_OFF)
on=$(cat "$OUT/c1-on.lookups"); off=$(cat "$OUT/c1-off.lookups")
echo "OBS c1: on: $a | off: $b"
echo "OBS c1 lookups: cache on $on, MAX_CACHED_STMT_COUNT=0 $off (N=$N)"
[ "$a" = "$b" ] && [ "${a%%=*}" = "LOOP sum" ] && [ $on -gt 0 ] && [ $((on * 2)) -lt $off ] && [ $off -ge $N ] && ok 1 "on=$on off=$off" || bad 1 "on=$on off=$off | $a | $b"

a=$(jdbc $PORT "$DB" ddl $N | tail -1); echo "OBS c2: $a"
case "$a" in "DDL cols=1,2,1 "*) ok 2 "$a";; *) bad 2 "$a";; esac

a=$(jdbc $PORT "$DB" two $N | tail -1); echo "OBS c3: $a"
case "$a" in "TWO sum="*"| sum="*) [ "$(echo "$a" | sed 's/TWO //; s/ | /\n/' | sort -u | wc -l)" = 1 ] && ok 3 "$a" || bad 3 "$a";; *) bad 3 "$a";; esac

if [ "$FOLD" = 1 ]; then
  a=$(jdbc $PORT "$DB" auto $N $PORT_AUTO | tail -1); echo "OBS c4: $a"
  case "$a" in "AUTO sums="*" var=7") s=${a#AUTO sums=}; s=${s% var=7}; [ "$(echo "$s" | tr ',' '\n' | sort -u | wc -l)" = 1 ] && ok 4 "$a" || bad 4 "$a";; *) bad 4 "$a";; esac
fi

broker stop
cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
[ "$cores_after" -eq "$cores_before" ] || { echo "CORES: $cores_before -> $cores_after"; FAIL=$((FAIL+1)); }
/usr/bin/grep -l -i 'assert' "$INST"/log/server/*.err 2>/dev/null | head -3
echo "FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"
echo "SMOKE_M664: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
