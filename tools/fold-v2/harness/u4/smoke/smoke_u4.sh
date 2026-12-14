#!/bin/bash
# smoke_u4.sh <install> <dbdir> <db> <port> <broker base> [<develop install>] — workspace #670 (U4): libcubridcs and the
# legacy request protocol gone. Rewrites the install's cubrid.conf (session conf + port) and cubrid_broker.conf;
# restores both on exit. MC=1 runs every program under use_system_malloc=yes and MALLOC_CHECK_=3 MALLOC_PERTURB_=165.
# Cases: 1 no program of the install needs or names libcubridcs (ldd, DT_NEEDED, strings)
#        2 thin csql (the csql executable's own body): DDL, DML, a session command over the wire, commit
#        3 an RW broker (DIRECT_HANDOFF): INSERT and SELECT through JDBC
#        4 an RO broker: SELECT works, INSERT is refused with -581
#        5 thin command tools: spacedb, paramdump, tranlist; cub_commdb lists the server; broker status
#        6 a client of the request protocol (csql of a develop install) is refused with -547 at once (no hang)
#        7 csql -S (libcubridsa) after the server stops
#        8 libcmdep (CUBRID Manager) links neither libcubridsa nor libcubridcs; its database tasks end with the error
#          naming #718, while the server runs
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; PORT="${4:?port}"; BB="${5:?broker base}"; DEV="${6:-}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/tools/fold-v2/harness/u4/smoke
OUT=$WS/.git_ignored_dir/scratch/ws670/smoke/out-${TAG:-run}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/ws670s.conf}
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0
if [ "${MC:-0}" = 1 ]; then export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; fi
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
judge() { if [ "$2" = 0 ]; then echo "CASE $1 PASS"; PASS=$((PASS+1)); else echo "CASE $1 FAIL"; FAIL=$((FAIL+1)); fi; }
has() { /usr/bin/grep -q -E "$2" "$1"; }
one() { # name port access_mode shm
  printf '\n[%%%s]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =2\nMAX_NUM_APPL_SERVER     =2\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =OFF\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =ON\nACCESS_MODE             =%s\nDIRECT_HANDOFF          =ON\n' "$1" "$2" "$4" "$3"
}
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
[ "${MC:-0}" = 1 ] && echo "use_system_malloc=yes" >> "$INST/conf/cubrid.conf"
{ printf '[broker]\nMASTER_SHM_ID           =%s\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n' $((BB + 90))
  one U4RW $((BB + 1)) RW $((BB + 91)); one U4RO $((BB + 2)) RO $((BB + 92)); } > "$INST/conf/cubrid_broker.conf"
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$WS/tools/fold-v2/harness/m648/smoke/LobJdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
jdbc() { p=$1; shift; timeout 120 java -cp "$OUT/java:$JAR" LobJdbc "$p" "$DB" dba "" "$@" 2>&1 | sed -E 's/\[CAS INFO[^]]*\]//; s/,\[SESSION-[0-9]+\]//; s/ +$//'; }

# 1: no program needs or names libcubridcs
: > "$OUT/c1.out"
ls "$INST"/lib/libcubridcs* >> "$OUT/c1.out" 2>/dev/null
for f in "$INST"/bin/* "$INST"/lib/*.so*; do
  [ -f "$f" ] && file -b "$f" | /usr/bin/grep -q ELF || continue
  readelf -d "$f" 2>/dev/null | /usr/bin/grep -q cubridcs && echo "NEEDED $f" >> "$OUT/c1.out"
  strings -a "$f" | /usr/bin/grep -q libcubridcs && echo "STRING $f" >> "$OUT/c1.out"
  ldd "$f" 2>/dev/null | /usr/bin/grep -q 'not found' && echo "NOTFOUND $f" >> "$OUT/c1.out"
done
[ ! -s "$OUT/c1.out" ]; judge 1 $?

"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
broker start; sleep 1

# 2: thin csql
printf 'DROP TABLE IF EXISTS u4t;\nCREATE TABLE u4t (id INT PRIMARY KEY, v VARCHAR(20));\nINSERT INTO u4t VALUES (1, %s), (2, %s);\nSELECT * FROM u4t ORDER BY 1;\n;schema u4t\n;commit\nSELECT COUNT(*) FROM u4t;\n' "'a'" "'b'" > "$OUT/c2.sql"
csql -u dba "$DB" -i "$OUT/c2.sql" > "$OUT/c2.out" 2>&1; echo "exit $?" >> "$OUT/c2.out"
has "$OUT/c2.out" "'b'" && has "$OUT/c2.out" 'u4t' && has "$OUT/c2.out" '^exit 0$' && ! has "$OUT/c2.out" 'ERROR'; judge 2 $?

# 3, 4: brokers
jdbc $((BB + 1)) "INSERT INTO u4t VALUES (3, 'c')" "COMMIT" "SELECT COUNT(*) FROM u4t" > "$OUT/c3.out"
has "$OUT/c3.out" '^1 OK 1$' && has "$OUT/c3.out" '^3 OK 3$'; judge 3 $?
jdbc $((BB + 2)) "SELECT COUNT(*) FROM u4t" "INSERT INTO u4t VALUES (4, 'd')" "SELECT COUNT(*) FROM u4t" > "$OUT/c4.out"
has "$OUT/c4.out" '^1 OK 3$' && has "$OUT/c4.out" '^2 ERR@sql -581' && has "$OUT/c4.out" '^3 OK 3$'; judge 4 $?

# 5: thin command tools, cub_commdb, broker status
{ cubrid spacedb "$DB" < /dev/null; echo "exit $?"; cubrid paramdump "$DB" < /dev/null | head -5; echo "exit ${PIPESTATUS[0]}";
  cubrid tranlist "$DB" < /dev/null; echo "exit $?"; cub_commdb -P < /dev/null; echo "exit $?";
  cubrid broker status -b < /dev/null; echo "exit $?"; } > "$OUT/c5.out" 2>&1
[ "$(/usr/bin/grep -c '^exit 0$' "$OUT/c5.out")" = 5 ] && has "$OUT/c5.out" "$DB" && has "$OUT/c5.out" 'u4ro'; judge 5 $?

# 6: a client of the request protocol
if [ -n "$DEV" ]; then
  (export CUBRID="$DEV" PATH="$DEV/bin:$PATH" CUBRID_CUBRID_PORT_ID=$PORT; unset MALLOC_CHECK_ MALLOC_PERTURB_;
   timeout 60 "$DEV/bin/csql" -C -u dba "$DB" -c "SELECT 1" < /dev/null; echo "exit $?") > "$OUT/c6.out" 2>&1
  # the client reports only a failed connect; the server's log names the refusal
  has "$OUT/c6.out" '^ERROR' && has "$OUT/c6.out" '^exit 1$' && \
    /usr/bin/grep -q 'ERROR CODE = -547' $(ls -t "$INST"/log/server/"$DB"_*.err | head -1); judge 6 $?
fi

# 8: libcmdep's database tasks
cc -o "$OUT/cmdep_probe" "$HERE/cmdep_probe.c" -ldl > "$OUT/c8.cc" 2>&1
{ readelf -d "$INST/lib/libcmdep.so" | /usr/bin/grep -E 'NEEDED.*cubrid(sa|cs)'; "$OUT/cmdep_probe" "$INST/lib/libcmdep.so" "$DB"; echo "exit $?"; } > "$OUT/c8.out" 2>&1
[ "$(/usr/bin/grep -c ' 1320 .*workspace#718$' "$OUT/c8.out")" = 4 ] && has "$OUT/c8.out" '^exit 0$' && ! has "$OUT/c8.out" 'NEEDED'; judge 8 $?

# 7: csql -S
broker stop; "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
csql -S -u dba "$DB" -c "SELECT COUNT(*) FROM u4t" > "$OUT/c7.out" 2>&1; echo "exit $?" >> "$OUT/c7.out"
has "$OUT/c7.out" '^ +3$' && has "$OUT/c7.out" '^exit 0$'; judge 7 $?

echo "OUT $OUT"
echo "SMOKE_U4: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
