#!/bin/bash
# smoke_m650.sh <install> <dbdir> <db> — what a JDBC and a CCI client with altHosts do when the first broker's
# session is refused. FOLD=1 (default): the fold (every CAS broker hands over); FOLD=0: CAS processes of a develop
# install, the baseline (diff the OBS lines).
# Brokers: RW 36801, SO 36803 (slave-only: a server without HA is active and refuses it). 36850 = fake.py "log",
# an altHost that only records it was dialed.
# Rewrites the install's cubrid.conf (session conf) and cubrid_broker.conf; restores both on exit.
# Cases: 1 control: RW broker, both drivers run SELECT 1
#        2 SO broker first, altHosts = RW broker: the session is refused, the driver goes on and runs SELECT 1
#        3 RW broker first, a database no server listens for while another database's server takes the broker's
#          type, altHosts = 36850: not judged (the refusal is after the ack: the altHost is not dialed)
#        4 SO broker, no altHosts: the error the application sees (not judged)
#        5 the server stopped (no server listens on the host), RW broker first, altHosts = 36850: dialed
#        6 the server started again: the RW broker serves both drivers, the SO broker is refused again
# EXPECT=1 judges cases 1, 2, 5, 6.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m650/smoke
OUT=$HERE/out-${TAG:-$(basename "$(dirname "$INST")")}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
FOLD=${FOLD:-1}
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"; [ -f "$JAR" ] || JAR=$HOME/release/CUBRID-cas-fold-v2/jdbc/cubrid_jdbc.jar
CCI="$INST"; [ -f "$CCI/cci/lib/libcascci.so" ] || CCI=$HOME/release/CUBRID-cas-fold-v2
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0; fp=
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  [ -n "$fp" ] && kill $fp 2>/dev/null
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
one() { # name port access_mode shm
  printf '\n[%%%s]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =3\nMAX_NUM_APPL_SERVER     =3\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =OFF\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =ON\nACCESS_MODE             =%s\n' "$1" "$2" "$4" "$3"
}
{ printf '[broker]\nMASTER_SHM_ID           =36890\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
  one M650RW 36801 RW 36891; one M650SO 36803 SO 36893; } > "$OUT/cubrid_broker.conf"
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
cp "$OUT/cubrid_broker.conf" "$INST/conf/cubrid_broker.conf"
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/M650Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
gcc -o "$OUT/m650cci" "$HERE/m650cci.c" -I"$CCI/include" -L"$CCI/cci/lib" -lcascci -Wl,-rpath,"$CCI/cci/lib" > "$OUT/gcc.out" 2>&1 || { echo "ABORT: gcc"; cat "$OUT/gcc.out"; exit 2; }
# the lines to diff: no CAS info, no host list
strip() { head -1 | sed -E 's/\[CAS INFO.*$//; s/ +$//' | cut -c1-150; }
jdbc() { timeout 120 java -cp "$OUT/java:$JAR" M650Jdbc "$@" 2>&1 | strip; }
cci() { timeout 120 "$OUT/m650cci" "$@" 2>&1 | strip; }
RW=36801; SO=36803; LOG=36850
python3 "$HERE/fake.py" "$OUT/conn.log" $LOG:log & fp=$!
n=0
alt() { c=$(/usr/bin/grep -c "^$LOG " "$OUT/conn.log" 2>/dev/null); echo $((c - n)); n=$c; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
judge() { # case, ok?
  [ "${EXPECT:-0}" = 1 ] || return 0
  if [ "$2" = 0 ]; then echo "CASE $1 PASS"; PASS=$((PASS+1)); else echo "CASE $1 FAIL"; FAIL=$((FAIL+1)); fi
}
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; cat "$OUT/start.out"; exit 2; }
broker start; sleep 1

a=$(jdbc $RW $DB -); b=$(cci $RW $DB -)
echo "OBS 1 rw jdbc: $a"; echo "OBS 1 rw cci: $b"
[ "$a" = "OK 1" ] && [ "$b" = "OK 1" ]; judge 1 $?

a=$(jdbc $SO $DB $RW); b=$(cci $SO $DB $RW)
echo "OBS 2 so,alt=rw jdbc: $a"; echo "OBS 2 so,alt=rw cci: $b"
[ "$a" = "OK 1" ] && [ "$b" = "OK 1" ]; judge 2 $?

a=$(jdbc $RW nosuchdb $LOG); na=$(alt); b=$(cci $RW nosuchdb $LOG); nb=$(alt)
echo "OBS 3 nodb,alt=log jdbc: alt=$na $a"; echo "OBS 3 nodb,alt=log cci: alt=$nb $b"

a=$(jdbc $SO $DB -); b=$(cci $SO $DB -)
echo "OBS 4 so jdbc: $a"; echo "OBS 4 so cci: $b"

"$CTL" stop "$DB" > "$OUT/c5-stop.out" 2>&1
a=$(jdbc $RW $DB $LOG); na=$(alt); b=$(cci $RW $DB $LOG); nb=$(alt)
echo "OBS 5 down,alt=log jdbc: alt=$na $a"; echo "OBS 5 down,alt=log cci: alt=$nb $b"
[ "$na" -ge 1 ] && [ "$nb" -ge 1 ]; judge 5 $?

"$CTL" start "$DB" > "$OUT/c6-start.out" 2>&1
a=$(jdbc $RW $DB -); b=$(cci $RW $DB -); c=$(jdbc $SO $DB $RW)
echo "OBS 6 restarted rw jdbc: $a"; echo "OBS 6 restarted rw cci: $b"; echo "OBS 6 restarted so,alt=rw jdbc: $c"
[ "$a" = "OK 1" ] && [ "$b" = "OK 1" ] && [ "$c" = "OK 1" ]; judge 6 $?

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "cores: $cores_before -> $cores_after"
[ "${EXPECT:-0}" = 1 ] && { echo "PASS=$PASS FAIL=$FAIL"; [ $FAIL -eq 0 ] && [ "$cores_before" = "$cores_after" ]; exit $?; }
exit 0
