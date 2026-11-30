#!/bin/bash
# smoke_m653.sh <install> <dbdir> <db> — what the develop merge of map ticket #653 changes for a fold session:
# CBRD-27950 (a client that reconnects to its kept session finds its transaction settings, client parameters and
# login () user), CBRD-27579 (a routine inside a statement), CBRD-26793 (a routine's SQL as a deadlock victim).
# Brokers: M653A 36801 (KEEP_CONNECTION=AUTO, one slot: a second connect makes the first session yield),
# M653 36802 (ON). Rewrites the install's cubrid.conf (session conf) and cubrid_broker.conf; restores both on exit.
# Prints the observations (OBS lines) of each scenario; EXPECT=1 also judges them against the merged behavior.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m653/smoke
OUT=$HERE/out-${TAG:-$(basename "$(dirname "$INST")")}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
PA=36801; PO=36802
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
JAR="$INST/jdbc/cubrid_jdbc.jar"
BAK="$OUT/confbak"; mkdir -p "$BAK"; cp "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$BAK/"
PASS=0; FAIL=0
broker() { cubrid broker "$1" < /dev/null > "$OUT/broker-$1.$(date +%s%N)" 2>&1; }
cleanup() {
  broker stop
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$BAK/cubrid.conf" "$BAK/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
# FOLD=0: a develop install, whose brokers have CAS processes (the baseline the fold is compared with)
[ "${FOLD:-1}" = 1 ] && HANDOFF='DIRECT_HANDOFF          =ON\n' || HANDOFF=''
one() { printf '\n[%%%s]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =%s\nMAX_NUM_APPL_SERVER     =%s\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =ON\nSESSION_TIMEOUT         =300\nKEEP_CONNECTION         =%s\n%b' "$1" "$2" "$3" "$3" "$5" "$4" "$HANDOFF"; }
{ printf '[broker]\nMASTER_SHM_ID           =36890\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
  one M653A $PA 1 AUTO 36891; one M653 $PO 4 ON 36892; } > "$INST/conf/cubrid_broker.conf"
mkdir -p "$OUT/java"; javac -d "$OUT/java" "$HERE/M653Jdbc.java" > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; cat "$OUT/javac.out"; exit 2; }
jdbc() { p=$1; shift; timeout 300 java -cp "$OUT/java:$JAR" M653Jdbc $p "$DB" "$@" 2>&1; }
cores_before=$(ls /data/core/ 2>/dev/null | grep -c -E "cub_|cub_broker|java")
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; cat "$OUT/start.out"; exit 2; }
csql -u dba "$DB" -c "DROP USER m653u; DROP USER m653v; DROP USER m653n;" > /dev/null 2>&1
csql -u dba "$DB" -c "CREATE USER m653u; CREATE USER m653v PASSWORD 'pw1'; CREATE USER m653n;" > "$OUT/users.out" 2>&1
broker start; sleep 1
if [ -n "${GDB_CMDS:-}" ]; then
  # a probe run: breakpoints that print and continue, on the live server
  spid=""; for p in $(pgrep -u "$(id -u)" -x cub_server); do [ "$(readlink /proc/$p/exe)" = "$(readlink -f "$INST/bin/cub_server")" ] && spid=$p; done
  gdb -p "$spid" -batch -x "$GDB_CMDS" > "$OUT/gdb.out" 2>&1 &
  sleep 8
fi
only() { case " ${ONLY:-$1} " in *" $1 "*) return 0;; esac; return 1; }

# scenario <name> <port> <args...>: the OBS lines on one line
scen() { n=$1; shift; jdbc "$@" > "$OUT/$n.out"; echo "$n: $(grep '^OBS' "$OUT/$n.out" | sed 's/^OBS //' | tr '\n' '|') $(grep -c '^DONE' "$OUT/$n.out")"; }
want() { # want <name> <extended regex over the scenario's line>
  [ "${EXPECT:-0}" = 1 ] || return 0
  if echo "$LINE" | grep -qE "$2"; then echo "CASE $1 PASS"; PASS=$((PASS+1)); else echo "CASE $1 FAIL want /$2/"; FAIL=$((FAIL+1)); fi
}
only tran && { LINE=$(scen tran $PA tran); echo "$LINE"
want tran 'before rc wait 10s OK\|set OK OK\|set_sql rr wait 3s ERR [-0-9]+\|resumed rr wait 3s ERR [-0-9]+\| 1$'; }
only prm && { LINE=$(scen prm $PA prm); echo "$LINE"
want prm 'q1 m653\|q2 m653\|q3 ERR [-0-9]+\| 1$'; }
only login-dba && { LINE=$(scen login-dba $PA login dba "" m653u ""); echo "$LINE"
want login-dba 'u1 M653U\|u2 M653U\|u3 M653U\|u4 M653U\| 1$'; }
only login-nondba-pw && { LINE=$(scen login-nondba-pw $PA login m653n "" m653v pw1); echo "$LINE"
want login-nondba-pw 'u1 M653V\|u2 ERR -1422\|u3 ERR -1422\|u4 ERR -1422\| 1$'; }
only login-nondba-nopw && { LINE=$(scen login-nondba-nopw $PA login m653n "" m653u ""); echo "$LINE"
want login-nondba-nopw 'u1 M653U\|u2 M653U\|u3 M653U\|u4 M653U\| 1$'; }
only sp && { LINE=$(scen sp $PO sp); echo "$LINE"
want sp 'commit_in_query ERR -889\|dml_in_query ERR -889\|write_other_in_dml OK\|write_same_in_dml ERR -889\|call_alone OK\|rows 1 2\| 1$'; }
only victim && { LINE=$(scen victim $PO victim); echo "$LINE"
want victim 'a_call (OK b_call ERR -72|ERR -72 b_call OK)\|commit (OK ERR -?[0-9]+|ERR -?[0-9]+ OK|OK OK)\|rows (1 10|10 1)\| 1$'; }
grep -h 'session renewed\|restore v1\|ignored, resent\|not restored' "$INST"/log/broker/sql_log/M653*.log 2>/dev/null | cut -c1-160 | sort | uniq -c | head -8
cores_after=$(ls /data/core/ 2>/dev/null | grep -c -E "cub_|cub_broker|java")
[ "$cores_after" -eq "$cores_before" ] || { echo "CORES: $cores_before -> $cores_after"; FAIL=$((FAIL+1)); }
grep -l -i 'assert' "$INST"/log/server/*.err 2>/dev/null | head -3
echo "OUT $OUT"
echo "SMOKE_M653: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
