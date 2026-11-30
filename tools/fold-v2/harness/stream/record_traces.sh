#!/bin/bash
# record_traces.sh - Record TLATRACE runs on ~/optdebug/CUBRID-cas-fold-v2-tla-stream
# for StreamOwnershipTrace and StreamBoundaryTrace.
set -eu
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/fold-v2/stream
INST=$HOME/optdebug/CUBRID-cas-fold-v2-tla-stream
DBDIR=$WS/.git_ignored_dir/scratch/fold-v2/smoke/db
DB=foldv2s0
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
TDIR=$S/traces
mkdir -p "$TDIR"

export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$HOME/.local/bin:$INST/bin:$PATH"
BAK="$TDIR/confbak"
mkdir -p "$BAK"
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"

cleanup() {
  cubrid broker stop < /dev/null > "$TDIR/final-bstop.log" 2>&1 || true
  "$CTL" stop "$DB" > "$TDIR/final-sstop.log" 2>&1 || true
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT

write_brokers() {
  cat > "$INST/conf/cubrid_broker.conf" <<EOF
[broker]
MASTER_SHM_ID           =36880
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%TRACE_RW]
SERVICE                 =ON
BROKER_PORT             =36801
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =36881
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON

[%TRACE_AUTO]
SERVICE                 =ON
BROKER_PORT             =36802
MIN_NUM_APPL_SERVER     =1
MAX_NUM_APPL_SERVER     =1
APPL_SERVER_SHM_ID      =36882
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =AUTO
DIRECT_HANDOFF          =ON
EOF
}

run_one() {
  local name="$1" port="$2" ro="$3" extra="${4:-}"
  local tf="$TDIR/${name}.trace"
  : > "$tf"
  (cd "$WS" && CONF="$S/stream.conf" CUBRID="$INST" just conf > "$TDIR/conf-${name}.out" 2>&1)
  if [ "$ro" = "1" ]; then
    echo "read_only=yes" >> "$INST/conf/cubrid.conf"
  fi
  write_brokers
  CUBRID_TLATRACE_OUT="$tf" "$CTL" start "$DB" > "$TDIR/start-${name}.out" 2>&1
  cubrid broker start < /dev/null > "$TDIR/bstart-${name}.out" 2>&1
  sleep 1
  if [ -n "$extra" ]; then
    python3 "$S/probe_trace_scenarios.py" "$name" "$port" "$DB" dba "" "$extra"
  else
    python3 "$S/probe_trace_scenarios.py" "$name" "$port" "$DB" dba ""
  fi
  sleep 0.5
  cubrid broker stop < /dev/null > "$TDIR/bstop-${name}.out" 2>&1
  "$CTL" stop "$DB" > "$TDIR/stop-${name}.out" 2>&1
  echo "RECORDED $name: $(wc -l < "$tf") raw lines -> $tf"
}

run_one o_multi 36801 0
run_one o_concurrent_dl 36801 0
run_one o_auto_expire 36802 0 135
run_one b_cancel_h2 36801 0
run_one b_ro_gate 36801 1

echo "TRACE_FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | awk '{print $1}')"
