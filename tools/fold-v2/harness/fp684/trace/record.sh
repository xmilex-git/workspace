#!/bin/bash
# record.sh <install> <db> — the recorded run of the trace validation: workspace #684: weak class locks on the fastpath against DDL, lockdb, a timeout,
# a deadlock, an escalation, the foreign key parent check and a DML/DDL mix, through a DIRECT_HANDOFF=ON broker (FOLD=0:
# a develop install through a CAS broker, the baseline). Creates its own database under its output directory.
# Rewrites the install's cubrid.conf and cubrid_broker.conf; restores both on exit. OBS lines must equal the baseline's.
set -u
INST="${1:?install}"; DB="${2:-f684}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fp684/fold-v2/fp684/trace
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/scratch/fp684/conf/fp684.conf}
FOLD=${FOLD:-1}; PORT=37401
mkdir -p "$OUT/db/$DB" "$OUT/java"
export CUBRID_TLA_TRACE="$OUT/trace.log"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
cleanup() {
  cubrid broker stop < /dev/null > "$OUT/broker.stop" 2>&1
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
{ printf '[broker]\nMASTER_SHM_ID           =37490\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n\n[%%F684]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =5\nMAX_NUM_APPL_SERVER     =5\nAPPL_SERVER_SHM_ID      =37491\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =OFF\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =AUTO\n' $PORT
  [ "$FOLD" = 1 ] && echo "DIRECT_HANDOFF          =ON"; } > "$INST/conf/cubrid_broker.conf"
javac -d "$OUT/java" "$HERE/Fp684Trace.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=128M --log-volume-size=64M $DB en_US.utf8 < /dev/null > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; tail -3 "$OUT/start.out"; exit 2; }
spid=$(pgrep -u $USER -f "cub_server $DB\$" | head -1)
cubrid broker start < /dev/null > "$OUT/broker.start" 2>&1; sleep 1
cd "$OUT" && timeout 600 java -cp "$OUT/java:$JAR" Fp684Trace $PORT $DB $OUT/trace.log > "$OUT/jdbc.out" 2>&1; rc=$?
cat "$OUT/jdbc.out"
alive=no; kill -0 "$spid" 2> /dev/null && alive=yes
cubrid broker stop < /dev/null > "$OUT/broker.stop" 2>&1
"$CTL" stop "$DB" > "$OUT/stop.out" 2>&1; src=$?
cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
errs=$(cat "$INST"/log/server/${DB}_*.err 2> /dev/null | /usr/bin/grep -c -i -E 'assert|leak|fatal|internal error')
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) fold=$FOLD"
echo "INFO cores: $cores_before -> $cores_after; server alive at end: $alive; stop rc=$src; err-log assert/leak/fatal lines: $errs"
[ $rc -eq 0 ] && /usr/bin/grep -q '^DONE$' "$OUT/jdbc.out" && [ "$alive" = yes ] && [ "$cores_before" = "$cores_after" ] && [ $src -eq 0 ] && { echo "SMOKE PASS $(/usr/bin/grep -c '^OBS' "$OUT/jdbc.out") OBS lines"; exit 0; }
echo "SMOKE FAIL rc=$rc"; exit 1
