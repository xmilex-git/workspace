#!/bin/bash
# probe_broker.sh <install> — map ticket #696: how long a JDBC connection through a broker waits for a server that
# is stopped (SIGSTOP), per connection_timeout of cubrid.conf (CTS, default "2 5 0 -1"). FOLD=1: DIRECT_HANDOFF
# broker (the wait is the broker's, for HANDOFF_ACK); FOLD=0 on a develop install is the baseline (the wait is the
# CAS's, for SERVER_CONNECTED). Every run creates its own database under its output directory.
# Rewrites the install's cubrid.conf and cubrid_broker.conf (restored on exit).
set -u
INST="${1:?install}"; DB=ws696
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
H=$WS/tools/fold-v2/harness/r696
OUT=$WS/.git_ignored_dir/scratch/ws696/probe/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/ws696.conf}
FOLD=${FOLD:-1}; BPORT=36201
mkdir -p "$OUT/db/$DB" "$OUT/java" "$OUT/confbak"
# (an install unpacked from a CI archive finds its libraries by LD_LIBRARY_PATH)
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR=$INST/jdbc/cubrid_jdbc.jar
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/confbak/"
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
SP=0
cleanup() {
  [ "$SP" != 0 ] && kill -CONT $SP 2> /dev/null
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/confbak/cubrid.conf" "$OUT/confbak/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
{ cat <<EOC
[broker]
MASTER_SHM_ID           =36290
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%WS696]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =2
APPL_SERVER_SHM_ID      =36291
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
KEEP_CONNECTION         =ON
EOC
[ "$FOLD" = 1 ] && echo "DIRECT_HANDOFF          =ON"; } > "$OUT/cubrid_broker.conf"
javac -d "$OUT/java" "$H/B4Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
mypid() { local p; for p in $(pgrep -u "$(id -un)" -x "$1"); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/$1" ] && echo $p; done | head -1; }
# t <label>: one JDBC connection + SELECT 1, its exit code, wall time and first output
t() { local s=$(date +%s.%N); timeout 40 java -cp "$OUT/java:$JAR" B4Jdbc $BPORT $DB dba "" 'SELECT 1' > "$OUT/last.out" 2>&1 < /dev/null; local rc=$?
  printf 'P ct=%s %s rc=%s %.1fs | %s\n' "$CT" "$1" $rc $(echo "$(date +%s.%N) - $s" | bc) "$(sed -E 's/\[CAS INFO[^]]*\]//; s/,\[SESSION-[0-9]+\]//; s/ +$//' "$OUT/last.out" | tr '\n' '|' | cut -c1-200)"; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
for CT in ${CTS:-2 5 0 -1}; do
  # the server starts under the session conf as it is (cubrid server start cannot reach cub_master with 0); the
  # broker and its CASes read the conf with connection_timeout=CT
  (cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
  cp "$OUT/cubrid_broker.conf" "$INST/conf/cubrid_broker.conf"
  "$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }
  SP=$(mypid cub_server)
  sed -e "\$a connection_timeout=$CT" "$SESSCONF" > "$OUT/session.conf"
  (cd $WS && CONF=$OUT/session.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
  # first: no CAS of this broker has a connection to the server yet
  broker start; sleep 1
  kill -STOP $SP
  t stopped-first
  kill -CONT $SP; sleep 1
  t after
  broker stop; broker start; sleep 1
  # warm: both CASes served a connection to this database before (KEEP_CONNECTION=ON)
  t up
  t up-again
  kill -STOP $SP
  t stopped-warm
  kill -CONT $SP; sleep 1
  t after
  broker stop
  (cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1)
  "$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1; SP=0
done
echo "INFO cores: $cores_before before, $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2) after"
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) FOLD=$FOLD"
echo "OUT $OUT"
