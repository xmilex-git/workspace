#!/bin/bash
# run.sh [n]: cost of formatting bind values, release install of ws-677: SQL_LOG=OFF vs ON brokers on one server,
# each twice, plus perf's share of the bind formatting in the ON run.
set -u
N="${1:-200000}"
WS=/home/cubrid/dev/workspace; CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/r677/bindcost; OUT=$HERE/out; DB=r677
INST=/home/cubrid/release/CUBRID-cas-fold-v2-677
export CUBRID="$INST" CUBRID_DATABASES="$HERE/db" PATH="$INST/bin:$PATH" CUBRID_TMP=$HERE/t
mkdir -p "$OUT" "$CUBRID_DATABASES" "$CUBRID_TMP"
(cd $WS && CONF=$WS/.git_ignored_dir/conf/r677.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT conf"; exit 2; }
cp -p "$INST/conf/cubrid_broker.conf" "$OUT/cubrid_broker.conf.bak"
bk() { printf '[%%%s]\nSERVICE=ON\nBROKER_PORT=%s\nMIN_NUM_APPL_SERVER=2\nMAX_NUM_APPL_SERVER=2\nAPPL_SERVER_SHM_ID=%s\nLOG_DIR=log/broker/sql_log\nERROR_LOG_DIR=log/broker/error_log\nSQL_LOG=%s\nSLOW_LOG=OFF\nKEEP_CONNECTION=AUTO\nDIRECT_HANDOFF=ON\n\n' "$@"; }
{ printf '[broker]\nMASTER_SHM_ID=36590\nADMIN_LOG_FILE=log/broker/cubrid_broker.log\n\n'; bk BCOFF 36501 36591 OFF; bk BCON 36502 36592 ON; } > "$INST/conf/cubrid_broker.conf"
cleanup() {
  cubrid broker stop < /dev/null > "$OUT/broker.stop" 2>&1
  "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
  cp -p "$OUT/cubrid_broker.conf.bak" "$INST/conf/cubrid_broker.conf"
}
trap cleanup EXIT
if [ ! -d "$CUBRID_DATABASES/$DB" ]; then
  mkdir -p "$CUBRID_DATABASES/$DB" && (cd "$CUBRID_DATABASES/$DB" && cubrid createdb --db-volume-size=128M --log-volume-size=128M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT createdb"; exit 2; }
  csql -S -u dba $DB -c "create table bc (a int primary key, s1 varchar(20), s2 varchar(20), s3 varchar(20), s4 varchar(20), s5 varchar(20), i1 int, i2 int, i3 int, i4 int); insert into bc select rownum - 1, 'x','x','x','x','x',0,0,0,0 from db_class a, db_class b limit 1000;" > "$OUT/load.out" 2>&1
fi
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT start"; tail -3 "$OUT/start.out"; exit 2; }
cubrid broker start < /dev/null > "$OUT/broker.start" 2>&1
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/BindCost.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT javac"; exit 2; }
j() { java -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" BindCost "jdbc:cubrid:127.0.0.1:$1:$DB:::" "$N"; }
SPID=$(pgrep -u "$USER" -x cub_server -a | /usr/bin/grep -w "$DB" | awk '{print $1}' | head -1)
echo "server pid $SPID lib $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
for r in 1 2; do
  echo "run $r load $(cut -d' ' -f1 /proc/loadavg)"
  echo "OFF $(j 36501 2>&1 | tr '\n' ' ')"
  if [ $r = 2 ]; then perf record -F 999 -g -p "$SPID" -o "$OUT/perf.data" > "$OUT/perf.rec" 2>&1 & PP=$!; sleep 1; fi
  echo "ON  $(j 36502 2>&1 | tr '\n' ' ')"
  if [ $r = 2 ]; then kill -INT $PP; wait $PP 2>/dev/null; fi
done
perf report -i "$OUT/perf.data" --no-children --sort symbol 2>/dev/null | /usr/bin/grep -v '^#' | /usr/bin/grep -E '^ +[0-9]' | head -40 > "$OUT/perf.top"
perf report -i "$OUT/perf.data" --children --sort symbol 2>/dev/null | /usr/bin/grep -E 'cas_common_bind_value_log|cas_log_write|bind_value_write|bind_line|ut_time_string|fn_execute_internal|cas_log_end|vsnprintf' | /usr/bin/grep -E '^ +[0-9]' | head -20
ls -la "$INST/log/broker/sql_log/" | tail -4
