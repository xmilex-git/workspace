#!/bin/bash
# probe_cancel.sh <install> <dbdir> <db> <tag>: one RW broker (FOLD=1: DIRECT_HANDOFF=ON; FOLD=0: CAS processes
# of a develop install), then probe_cancel.py. Restores the install confs, stops broker and server.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; TAG="${4:?tag}"
FOLD=${FOLD:-1}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m661
OUT=$HERE/out-$TAG; mkdir -p "$OUT/confbak"
SESSCONF="${SESSCONF:-$WS/.git_ignored_dir/scratch/fold-v2/stream/stream.conf}"
BROKER_BASE="${BROKER_BASE:-36801}"; SHM_BASE="${SHM_BASE:-36880}"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" LD_LIBRARY_PATH="$INST/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" PATH="$HOME/.local/bin:$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/confbak/"
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cubrid commdb -S > "$OUT/master.stop" 2>&1 || true
  cp "$OUT/confbak/cubrid.conf" "$OUT/confbak/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd "$WS" && CONF="$SESSCONF" CUBRID="$INST" just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
{
cat <<EOC
[broker]
MASTER_SHM_ID           =$SHM_BASE
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%CANCEL_RW]
SERVICE                 =ON
BROKER_PORT             =$BROKER_BASE
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =$((SHM_BASE + 1))
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =ON
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =${KEEP:-ON}
EOC
[ "$FOLD" = 1 ] && echo "DIRECT_HANDOFF          =ON"
} > "$INST/conf/cubrid_broker.conf"
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
broker start
sleep 1
python3 "$HERE/probe_cancel.py" "$BROKER_BASE" "$DB" 2>&1 | tee "$OUT/probe.out"
echo "CORES: $cores_before -> $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)"
echo "FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | awk '{print $1}')"
