#!/bin/bash
# smoke_stream.sh <install> <dbdir> <db> <optdebug|release> [tag]
# Runs the folded byte-stream smoke suite (RW, AUTO, RO brokers) on <install>.
# Uses cubrid_port_id from SESSCONF (default .git_ignored_dir/conf/foldv2stream.conf) and
# broker ports BROKER_BASE..BROKER_BASE+2 (default 36801..36803), restores install confs on exit.
set -u
INST="${1:?install}"
DBDIR="${2:?dbdir}"
DB="${3:?db}"
MODE="${4:?optdebug|release}"
TAG="${5:-$MODE}"

WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/stream
OUT=$HERE/out-$TAG-$(date +%Y%m%d-%H%M%S)
SESSCONF="${SESSCONF:-$HERE/stream.conf}"
BROKER_BASE="${BROKER_BASE:-36801}"
SHM_BASE="${SHM_BASE:-36880}"

mkdir -p "$OUT"

export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$HOME/.local/bin:$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }

BAK="$OUT/confbak"
mkdir -p "$BAK"
cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"

PASS=0
FAIL=0
ok() { echo "LANE $1 PASS: $2"; PASS=$((PASS + 1)); }
bad() { echo "LANE $1 FAIL: $2"; FAIL=$((FAIL + 1)); }

broker() {
  BRD_DEBUG_LOG="$OUT/brd.log" cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1
}

cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cubrid commdb -S > "$OUT/master.stop" 2>&1 || true
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT

(cd "$WS" && CONF="$SESSCONF" CUBRID="$INST" just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; cat "$OUT/conf.out"; exit 2; }

PORT_RW=$BROKER_BASE
PORT_AUTO=$((BROKER_BASE + 1))

cat > "$INST/conf/cubrid_broker.conf" <<EOF
[broker]
MASTER_SHM_ID           =$SHM_BASE
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%STREAM_RW]
SERVICE                 =ON
BROKER_PORT             =$PORT_RW
MIN_NUM_APPL_SERVER     =4
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =$((SHM_BASE + 1))
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =ON
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =ON
DIRECT_HANDOFF          =ON

[%STREAM_AUTO]
SERVICE                 =ON
BROKER_PORT             =$PORT_AUTO
MIN_NUM_APPL_SERVER     =1
MAX_NUM_APPL_SERVER     =1
APPL_SERVER_SHM_ID      =$((SHM_BASE + 2))
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SQL_LOG                 =OFF
SESSION_TIMEOUT         =300
KEEP_CONNECTION         =AUTO
DIRECT_HANDOFF          =ON
EOF

cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
err_before=$(ls "$INST"/log/server/*.err 2>/dev/null | wc -l)

"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
broker start
sleep 1

# Lane 1: RW broker (cases 1-6 on optdebug, case 1 on release)
python3 "$HERE/probe_stream_full.py" "$MODE" "$PORT_RW" "$DB" dba "" > "$OUT/rw.out" 2>&1
if [ $? -eq 0 ]; then
  ok rw "$(tr '\n' '; ' < "$OUT/rw.out")"
else
  bad rw "$(tr '\n' '; ' < "$OUT/rw.out")"
fi

# Lane 2: AUTO broker (case 7, optdebug only because it exercises upload+download)
if [ "$MODE" = "optdebug" ]; then
  python3 "$HERE/probe_stream_full.py" auto "$PORT_AUTO" "$DB" dba "" "${EXPIRE_WAIT:-135}" > "$OUT/auto.out" 2>&1
  if [ $? -eq 0 ]; then
    ok auto "$(tr '\n' '; ' < "$OUT/auto.out")"
  else
    bad auto "$(tr '\n' '; ' < "$OUT/auto.out")"
  fi
fi

# Lane 3: Server read_only=yes write gate (Claim C5: CHECK_DB_MODIFICATION)
broker stop
"$CTL" stop "$DB" > "$OUT/ro-stop.out" 2>&1
echo "read_only=yes" >> "$INST/conf/cubrid.conf"
"$CTL" start "$DB" > "$OUT/ro-start.out" 2>&1 || { echo "ABORT: ro server start"; cat "$OUT/ro-start.out"; exit 2; }
broker start
sleep 1

python3 "$HERE/probe_stream_full.py" ro "$PORT_RW" "$DB" dba "" "$MODE" > "$OUT/ro.out" 2>&1
if [ $? -eq 0 ]; then
  ok ro "$(tr '\n' '; ' < "$OUT/ro.out")"
else
  bad ro "$(tr '\n' '; ' < "$OUT/ro.out")"
fi

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
if [ "$cores_after" -ne "$cores_before" ]; then
  echo "CORES: $cores_before -> $cores_after"
  FAIL=$((FAIL + 1))
fi

# Check server error log for assertion failures from this run
if /usr/bin/grep -qi 'Assertion .* failed\|assert' "$INST"/log/server/"${DB}"_*.err 2>/dev/null; then
  echo "ASSERT_LOG_HIT"
  /usr/bin/grep -i 'Assertion .* failed\|assert' "$INST"/log/server/"${DB}"_*.err | tail -n 5
fi

echo "FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | awk '{print $1}')"
echo "SMOKE_STREAM($TAG): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
