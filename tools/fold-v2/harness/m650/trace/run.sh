#!/bin/bash
# run.sh <name> <rw|race|so> — record one run of the instrumented build (tla650 install) into trace/<name>.raw.
# One broker per run: rw and race a read-write broker, so a slave-only one. The HA state moves by
# `cubrid changemode` under CUBRID_TLA_B3_HB (the change runs as the heartbeat's).
set -u
NAME="${1:?name}"; SC="${2:?scenario}"
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
INST=$HOME/optdebug/CUBRID-cas-fold-v2-tla650; DBDIR=$S/smoke/db; DB=foldv2s0
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
T=$S/m650/trace; H=$S/m650/smoke
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"; [ -f "$JAR" ] || JAR=$HOME/release/CUBRID-cas-fold-v2/jdbc/cubrid_jdbc.jar
(cd $WS && CONF=$WS/.git_ignored_dir/conf/foldv2s0.conf CUBRID=$INST just conf > $T/$NAME.conf.out 2>&1) || { echo "ABORT: conf"; exit 2; }
[ "$SC" = so ] && MODE=SO || MODE=RW
printf '[broker]\nMASTER_SHM_ID           =36890\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n\n[%%M650T]\nSERVICE                 =ON\nBROKER_PORT             =36801\nMIN_NUM_APPL_SERVER     =3\nMAX_NUM_APPL_SERVER     =3\nAPPL_SERVER_SHM_ID      =36891\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =OFF\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =ON\nACCESS_MODE             =%s\n' $MODE > "$INST/conf/cubrid_broker.conf"
mkdir -p $T/java; javac -d $T/java $H/M650Jdbc.java || exit 2
jdbc() { echo "connect $1: $(timeout 60 java -cp "$T/java:$JAR" M650Jdbc 36801 "$1" - 2>&1 | head -1 | cut -c1-90)"; sleep 1; }
broker() { cubrid broker "$1" < /dev/null > "$T/$NAME.broker-$1.out" 2>&1; sleep 1; }
mode() { echo "changemode $1: $(cubrid changemode -m "$1" $DB < /dev/null 2>&1 | tail -1)"; sleep 1; }
: > $T/$NAME.raw
export CUBRID_TLATRACE_OUT=$T/$NAME.raw CUBRID_TLA_B3_HB=1
[ "$SC" = race ] && export CUBRID_TLA_M650_SEND_DELAY_MS=3000
"$CTL" start $DB > $T/$NAME.start.out 2>&1 || { echo "ABORT: start"; exit 2; }
broker start
{
case $SC in
rw)
  jdbc $DB; jdbc nosuchdb
  mode standby; jdbc $DB
  mode active; jdbc $DB
  broker stop; broker start; jdbc $DB
  "$CTL" stop $DB > $T/$NAME.stop1.out 2>&1; sleep 1; jdbc $DB
  "$CTL" start $DB > $T/$NAME.start2.out 2>&1; jdbc $DB
  ;;
race)
  jdbc $DB
  mode standby & sleep 1; jdbc $DB        # the changer holds its send: the broker's copy still admits
  mode active & wait; sleep 4; jdbc $DB   # a second changer wrote while the first one held the mutex
  ;;
so)
  jdbc $DB
  mode standby; jdbc $DB
  mode active; jdbc $DB
  ;;
esac
} > $T/$NAME.out 2>&1
broker stop
"$CTL" stop $DB > $T/$NAME.stop.out 2>&1
unset CUBRID_TLATRACE_OUT CUBRID_TLA_B3_HB CUBRID_TLA_M650_SEND_DELAY_MS
cp $S/b1a/confbak/optdebug/cubrid.conf $S/b1a/confbak/optdebug/cubrid_broker.conf "$INST/conf/"
cat $T/$NAME.out
[ "$SC" = so ] && B=4 || B=1
python3 -I $S/m650/events.py $T/$NAME.raw $T/$NAME.log $B 2> $T/$NAME.consts; echo "events rc=$? $(cat $T/$NAME.consts) raw=$(wc -l < $T/$NAME.raw) log=$(wc -l < $T/$NAME.log)"
