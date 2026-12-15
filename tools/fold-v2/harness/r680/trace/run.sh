#!/bin/bash
# run.sh <name> <standby|down|on>: one recorded HaNotice run on the instrumented install (scratch worktree cf680-tla,
# r680/instrument.py), raw events in .git_ignored_dir/scratch/r680/trace/<name>/<name>.raw.
#   standby: a read-write AUTO broker; both sessions idle; the server goes standby (its idle sessions end), c1 reads
#            (refused at the ack), the server goes active, c2 reads (acked, admitted)
#   on:      the same with KEEP_CONNECTION=ON
#   down:    the broker stops first; the server goes standby with no channel; the broker starts again; then as standby
#   tran:    as standby, but c1 holds a transaction across the change and commits after it (the boundary reset)
# The HA changes are `cubrid changemode` under CUBRID_TLA_B3_HB (the change runs as the heartbeat's).
set -u
NAME="${1:?name}"; SC="${2:?scenario}"
WS=/home/cubrid/dev/workspace
INST=${INST:-$HOME/optdebug/CUBRID-680-tla}
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
T=$WS/.git_ignored_dir/scratch/r680/trace/$NAME
DB=r680tr
PORT_CONF=$WS/.git_ignored_dir/conf/ws680tr.conf
[ -f "$PORT_CONF" ] || { echo "ABORT: claim the port first: just port-claim ws680tr ..."; exit 2; }
BP=$(( 20000 + 100 * ($(/usr/bin/grep -oE '^cubrid_port_id *= *[0-9]+' $PORT_CONF | /usr/bin/grep -oE '[0-9]+$') - 1700) + 1 ))
mkdir -p "$T/db" "$T/go"; rm -f "$T/go/go1" "$T/go/go2"
# a run's own CUBRID_TMP: the adoption socket ($CUBRID_TMP/CUBRID_adopt_<db>, else /tmp) is no other process's
mkdir -p "$T/t"
export CUBRID="$INST" CUBRID_DATABASES="$T/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib" CUBRID_TMP="$T/t"
BAK=$T/confbak; mkdir -p $BAK; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" $BAK/
cleanup() {
  cubrid broker stop < /dev/null > $T/broker-stop.out 2>&1
  "$CTL" stop $DB > $T/stop.out 2>&1
  cp $BAK/cubrid.conf $BAK/cubrid_broker.conf "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$PORT_CONF CUBRID=$INST just conf > $T/conf.out 2>&1) || { echo "ABORT: conf"; exit 2; }
KEEP=AUTO; [ "$SC" = on ] && KEEP=ON
printf '[broker]\nMASTER_SHM_ID           =%s\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n\n[%%R680T]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =3\nMAX_NUM_APPL_SERVER     =3\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =ON\nKEEP_CONNECTION         =%s\nACCESS_MODE             =RW\n' \
  $((BP + 10)) $BP $((BP + 11)) $KEEP > "$INST/conf/cubrid_broker.conf"
if [ ! -f "$T/db/$DB/${DB}_lgat" ]; then
  mkdir -p "$T/db/$DB"; (cd "$T/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=32M $DB en_US.utf8 < /dev/null > $T/createdb.out 2>&1) || { echo "ABORT: createdb"; exit 2; }
fi
mkdir -p $T/java; javac -cp "$INST/jdbc/cubrid_jdbc.jar" -d $T/java $WS/tools/fold-v2/harness/r680/trace/R680Trace.java > $T/javac.out 2>&1 || { echo ABORT javac; exit 2; }
: > $T/$NAME.raw
export CUBRID_TLATRACE_OUT=$T/$NAME.raw CUBRID_TLA_B3_HB=1
"$CTL" start $DB > $T/start.out 2>&1 || { echo "ABORT: start"; cat $T/start.out; exit 2; }
cubrid broker start < /dev/null > $T/broker-start.out 2>&1; sleep 1
mode() { echo "changemode $1: $(cubrid changemode -m "$1" -f $DB@localhost < /dev/null 2>&1 | tail -1)"; sleep 2; }
java -cp "$T/java:$INST/jdbc/cubrid_jdbc.jar" R680Trace "$T/$NAME.raw" "$T/go" "jdbc:cubrid:localhost:$BP:$DB:::" $SC > $T/client.out 2>&1 &
cp=$!
for _ in $(seq 1 60); do /usr/bin/grep -q '^idle' $T/client.out && break; sleep 1; done
sleep 1
if [ "$SC" = down ]; then cubrid broker stop < /dev/null > $T/broker-stop1.out 2>&1; sleep 2; fi
mode standby
if [ "$SC" = down ]; then cubrid broker start < /dev/null > $T/broker-start2.out 2>&1; sleep 2; fi
touch $T/go/go1; sleep 3
mode active
touch $T/go/go2
wait $cp
cat $T/client.out
echo "events: $(/usr/bin/grep -c TLATRACE $T/$NAME.raw)"
