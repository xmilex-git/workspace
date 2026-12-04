#!/bin/bash
# capture_upload.sh: record the driver upload-cancel runs (between, abort, late) on the TLATRACE-instrumented
# optdebug build of cas-fold-v2 into docs/tla/CBRD-27430-B5/traces/upload-<run>.log.
set -u
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
INST=$HOME/optdebug/CUBRID-cas-fold-v2; DBDIR=$S/smoke/db; DB=foldv2s0
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
TDIR=$WS/docs/tla/CBRD-27430-B5/traces; OUT=$S/m661/trace/out; mkdir -p "$OUT/confbak"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$HOME/.local/bin:$INST/bin:$PATH"
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/confbak/"
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop; "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cubrid commdb -S > /dev/null 2>&1 || true
  cp "$OUT/confbak/cubrid.conf" "$OUT/confbak/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd "$WS" && CONF="$S/stream/stream.conf" CUBRID="$INST" just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =36880
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%TRACE_RW]
SERVICE                 =ON
BROKER_PORT             =36801
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =2
APPL_SERVER_SHM_ID      =36881
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =ON
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON
EOC
for run in between abort late; do
  L="$TDIR/upload-$run.log"; rm -f "$L"
  B5_TLATRACE_UPLOAD="$L" "$CTL" start "$DB" > "$OUT/start-$run.out" 2>&1 || { echo "ABORT: start"; exit 2; }
  broker start; sleep 1
  python3 "$S/m661/trace/probe_trace.py" 36801 "$DB" "$L" "$run" 2>&1 | tail -n 2
  broker stop; "$CTL" stop "$DB" > "$OUT/stop-$run.out" 2>&1
  echo "$run: $(/usr/bin/grep -c '^TLATRACE' "$L") events"
done
echo "FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"
