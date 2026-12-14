#!/bin/bash
# #671 smoke: the DBA reserve of a fold server whose normal seats are full (max_clients=10, reserved_dba_clients=2),
# with thin csql sessions (DIRECT_CONNECT, client type CSQL: a normal client type).
# Usage: smoke.sh <install> [ENVX="VAR=v ..." for the server: the memory check]
# Needs the port claim ws671s (cubrid_port_id 1700). Prints one CASE line per check and RESULT: OK|FAILED.
set -u
INST="${1:?install}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws671/smoke-$(basename "$INST")
DBDIR=$OUT/db; DB=ws671db
mkdir -p "$DBDIR"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
holders=()
cleanup() {
  for p in "${holders[@]}"; do kill "$p" 2> /dev/null; done
  wait 2> /dev/null
  "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
  cp -p "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"
}
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws671s.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
# DEVELOP=1: a develop install has no reserved_dba_clients (the probe of what develop does; its CASE lines then
# show develop's outcomes against the fold's expectations)
if [ -n "${DEVELOP:-}" ]; then printf 'max_clients=10\n' >> "$INST/conf/cubrid.conf"
else printf 'max_clients=10\nreserved_dba_clients=2\n' >> "$INST/conf/cubrid.conf"; fi
[ -n "${USE_SYSTEM_MALLOC:-}" ] && printf 'use_system_malloc=yes\n' >> "$INST/conf/cubrid.conf"
if [ ! -f "$DBDIR/databases.txt" ] || ! grep -q "^$DB[[:space:]]" "$DBDIR/databases.txt"; then
  (cd "$DBDIR" && cubrid createdb --db-volume-size=64M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) \
    || { echo "ABORT: createdb"; exit 2; }
fi
eval "/usr/bin/env ${ENVX:-} $CTL start $DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; tail -5 "$OUT/start.out"; exit 2; }
csql -u dba -c "drop user dbm" "$DB" > /dev/null 2>&1
csql -u dba -c "create user dbm groups dba" "$DB" > "$OUT/user.out" 2>&1 || { echo "ABORT: create user"; exit 2; }

fail=0
check() {  # check <name> <want: ok|669|refused> <user> [password] : csql -u <user> -c 'select 1'
  local name=$1 want=$2 user=$3 out rc
  out=$(csql -u "$user" ${4:+-p "$4"} -c "select 1" "$DB" 2>&1 < /dev/null); rc=$?
  local got=ok
  if [ $rc -ne 0 ]; then
    if echo "$out" | grep -q 'max clients'; then got=669; else got=refused; fi
  fi
  echo "$out" > "$OUT/case-$name.out"
  if [ "$got" = "$want" ]; then echo "CASE $name: OK ($got)"; else echo "CASE $name: FAILED (want $want, got $got rc=$rc: $(echo "$out" | head -3 | tr '\n' ' '))"; fail=1; fi
}
hold_pw() {  # hold_pw <user> <password> <seconds>
  csql -u "$1" -p "$2" "$DB" < <(sleep "$3") > /dev/null 2>&1 &
  holders+=($!)
}
hold() {  # hold <user> <seconds>: a thin csql session that keeps its seat
  csql -u "$1" "$DB" < <(sleep "$2") > /dev/null 2>&1 &
  holders+=($!)
}
seated() { cubrid tranlist -s "$DB" 2>/dev/null > "$OUT/tranlist.out"; grep -cE '^ +[0-9]+\(' "$OUT/tranlist.out"; }

csql -u dba -c "alter user dbm password 'dbmpw'" "$DB" > /dev/null 2>&1
check badpw-normal refused dbm wrong
for i in $(seq 1 10); do hold public 90; done
for t in $(seq 1 50); do [ "$(seated)" -ge 10 ] && break; sleep 0.2; done
echo "INFO seated=$(seated)"
check public-refused 669 public
check dba-reserve ok dba
check dbm-reserve ok dbm dbmpw
check badpw-reserve refused dbm wrong
lock=$(cubrid lockdb -o /dev/null "$DB" 2>&1); [ $? -eq 0 ] && echo "CASE admin-tool-full: OK" || { echo "CASE admin-tool-full: FAILED $lock"; fail=1; }
hold dba 60; hold_pw dbm dbmpw 60
for t in $(seq 1 50); do [ "$(seated)" -ge 12 ] && break; sleep 0.2; done
echo "INFO seated=$(seated)"
check dba-reserve-full refused dba
lock=$(cubrid lockdb -o /dev/null "$DB" 2>&1); [ $? -eq 0 ] && echo "CASE admin-tool-all-full: OK" || { echo "CASE admin-tool-all-full: FAILED $lock"; fail=1; }
# a public session ends: a DBA of the reserve moves to its normal seat (the admin rule's move), so the reserve has
# a seat for the next DBA; a public connection that comes takes that normal seat at its login and the DBA counts in
# the reserve again: the non-DBA sessions stay at max_clients
kill "${holders[0]}"
for t in $(seq 1 50); do [ "$(seated)" -le 11 ] && break; sleep 0.2; done
echo "INFO seated=$(seated)"
check dba-after-move ok dba
check public-after-move ok public
hold public 60
for t in $(seq 1 50); do [ "$(seated)" -ge 12 ] && break; sleep 0.2; done
echo "INFO seated=$(seated)"
check dba-seat-retaken refused dba
check public-seat-retaken refused public
grep -l 'ASSERT\|assert' "$INST/log/server/"*"$DB"*.err 2>/dev/null | head -3 | sed 's/^/INFO assert in /'
[ $fail -eq 0 ] && echo "RESULT: OK" || echo "RESULT: FAILED"
