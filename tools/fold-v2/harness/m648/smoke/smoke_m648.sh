#!/bin/bash
# smoke_m648.sh <install> <dbdir> <db> — the LOB storage requests (es_posix_*) of a session's client half under the
# write gates: a driver's LOB calls (NEW, WRITE, READ) and LOB statements through an RW and an RO broker, on a
# normal server and on a read_only=yes server. FOLD=1 (default): DIRECT_HANDOFF=ON brokers (sessions in the
# server); FOLD=0: CAS processes of a develop install, the baseline the fold must match (diff the OBS lines).
# Rewrites the install's cubrid.conf (session conf) and cubrid_broker.conf; restores both on exit.
# Cases: 1 RW broker, normal server: LOB write, read, statement-side create/read/copy/delete, rollback
#        2 RO broker, normal server: LOB read; LOB write
#        3 RW broker, read_only server: LOB read and LOB create are refused (-185 with the text of -581, what a
#          CS client returns for a refused request) and the connection goes on; LOB statement refused (-581)
#        4 RO broker, read_only server: LOB read; LOB write
# Each case also prints the number of files in the database's lob directory. EXPECT=1 judges the cases.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m648/smoke
OUT=$HERE/out-${TAG:-$(basename "$(dirname "$INST")")}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
FOLD=${FOLD:-1}
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"; [ -f "$JAR" ] || JAR=$HOME/release/CUBRID-cas-fold-v2/jdbc/cubrid_jdbc.jar
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
one() { # name port access_mode shm
  printf '\n[%%%s]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =3\nMAX_NUM_APPL_SERVER     =3\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =OFF\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =ON\nACCESS_MODE             =%s\n' "$1" "$2" "$4" "$3"
  [ "$FOLD" = 1 ] && echo "DIRECT_HANDOFF          =ON"
}
{ printf '[broker]\nMASTER_SHM_ID           =36890\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
  one M648RW 36801 RW 36891; one M648RO 36802 RO 36892; } > "$OUT/cubrid_broker.conf"
conf() { # extra cubrid.conf lines
  (cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
  [ -n "${1:-}" ] && printf '%s\n' "$1" >> "$INST/conf/cubrid.conf"
  cp "$OUT/cubrid_broker.conf" "$INST/conf/cubrid_broker.conf"
}
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/LobJdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
# the lines to diff: no CAS info, no lob file names
jdbc() { p=$1; shift; timeout 120 java -cp "$OUT/java:$JAR" LobJdbc "$p" "$DB" dba "" "$@" 2>&1 | sed -E 's/\[CAS INFO[^]]*\]//; s#file:[^ ]*#<lob>#g; s#/[^ ]*/lob/[^ ]*#<lob>#g; s/,\[SESSION-[0-9]+\]//; s/ +$//'; }
RW=36801; RO=36802
LOBDIR=$(awk -v d="$DB" '$1 == d { sub(/^file:/, "", $5); print $5 }' "$DBDIR/databases.txt")
nlob() { find "$LOBDIR" -type f 2>/dev/null | wc -l; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
has() { /usr/bin/grep -q -E "$2" "$1"; }
run() { case " ${ONLY:-$1} " in *" $1 "*) return 0;; esac; return 1; }
obs() { sed "s/^/OBS $1: /" "$2"; echo "OBS $1: lob files $(nlob)"; }
judge() { # case, ok?
  [ "${EXPECT:-0}" = 1 ] || return 0
  if [ "$2" = 0 ]; then echo "CASE $1 PASS"; PASS=$((PASS+1)); else echo "CASE $1 FAIL"; FAIL=$((FAIL+1)); fi
}

conf ""
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
csql -u dba "$DB" -c "DROP TABLE IF EXISTS lobt; CREATE TABLE lobt (id INT PRIMARY KEY, b BLOB);" > "$OUT/fixture.out" 2>&1
find "$LOBDIR" -type f -delete 2>/dev/null
broker start; sleep 1

if run 1; then
  jdbc $RW "LOBW 1 3000" "COMMIT" "LOBR 1" "INSERT INTO lobt VALUES (2, BIT_TO_BLOB(X'0102'))" "SELECT BLOB_TO_BIT(b) FROM lobt WHERE id = 2" \
     "INSERT INTO lobt SELECT id + 10, b FROM lobt" "UPDATE lobt SET b = BIT_TO_BLOB(X'03') WHERE id = 2" "DELETE FROM lobt WHERE id = 12" "COMMIT" \
     "LOBR 11" "SELECT COUNT(*) FROM lobt" "LOBW 4 500" "ROLLBACK" "SELECT COUNT(*) FROM lobt" > "$OUT/c1.out"
  obs c1 "$OUT/c1.out"
  has "$OUT/c1.out" '^1 OK 1$' && has "$OUT/c1.out" '^3 OK len 3000 read 3000' && has "$OUT/c1.out" '^10 OK len 3000 read 3000' && has "$OUT/c1.out" '^14 OK 3$' && ! has "$OUT/c1.out" ERR; judge 1 $?
fi
if run 2; then
  jdbc $RO "LOBR 1" "LOBW 5 500" "LOBR 1" "INSERT INTO lobt VALUES (6, BIT_TO_BLOB(X'06'))" "SELECT BLOB_TO_BIT(b) FROM lobt WHERE id = 2" "COMMIT" "SELECT COUNT(*) FROM lobt" > "$OUT/c2.out"
  obs c2 "$OUT/c2.out"
  has "$OUT/c2.out" '^1 OK len 3000' && has "$OUT/c2.out" '^2 ERR@[a-z]+ -581' && has "$OUT/c2.out" '^4 ERR@sql -581' && has "$OUT/c2.out" '^7 OK 3$'; judge 2 $?
fi
if run 3 || run 4; then
  broker stop; "$CTL" stop "$DB" > "$OUT/ro-stop.out" 2>&1
  conf "read_only=yes"
  "$CTL" start "$DB" > "$OUT/ro-start.out" 2>&1 || { echo "ABORT: server start with read_only=yes"; exit 2; }
  broker start; sleep 1
fi
if run 3; then
  jdbc $RW "SELECT COUNT(*) FROM lobt" "LOBR 1" "SELECT COUNT(*) FROM lobt" "ROLLBACK" "SELECT BLOB_TO_BIT(b) FROM lobt WHERE id = 2" "SELECT COUNT(*) FROM lobt" > "$OUT/c3.out"
  jdbc $RW "LOBW 7 500" "SELECT COUNT(*) FROM lobt" "ROLLBACK" "INSERT INTO lobt VALUES (8, BIT_TO_BLOB(X'08'))" "ROLLBACK" "SELECT COUNT(*) FROM lobt" > "$OUT/c3w.out"
  obs c3 "$OUT/c3.out"; obs c3w "$OUT/c3w.out"
  has "$OUT/c3.out" '^1 OK 3$' && has "$OUT/c3.out" '^2 ERR@read -185' && has "$OUT/c3w.out" '^1 ERR@new -185' && ! has "$OUT/c3w.out" '^(1|4) OK'; judge 3 $?
fi
if run 4; then
  jdbc $RO "SELECT COUNT(*) FROM lobt" "LOBR 1" "SELECT COUNT(*) FROM lobt" "ROLLBACK" "SELECT COUNT(*) FROM lobt" > "$OUT/c4.out"
  jdbc $RO "LOBW 9 500" "SELECT COUNT(*) FROM lobt" > "$OUT/c4w.out"
  obs c4 "$OUT/c4.out"; obs c4w "$OUT/c4w.out"
  has "$OUT/c4.out" '^1 OK 3$' && has "$OUT/c4.out" '^2 ERR@read -185' && has "$OUT/c4w.out" '^1 ERR@new -185'; judge 4 $?
fi
cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
[ "$cores_after" -eq "$cores_before" ] || { echo "CORES: $cores_before -> $cores_after"; FAIL=$((FAIL+1)); }
echo "OUT $OUT"
echo "SMOKE_M648: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
