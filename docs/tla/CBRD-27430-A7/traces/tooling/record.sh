#!/bin/bash
# record.sh: runs of the instrumented build (TLATRACE) for docs/tla/CBRD-27430-A7, one server start per run
set -u
WS=/home/cubrid/dev/workspace; T=$WS/.git_ignored_dir/scratch/ws744/a7tla
INST=$HOME/optdebug/CUBRID-cf744tla
CTL=$WS/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=a7d2; OUT=$T/run; mkdir -p "$OUT/db/$DB" "$T/traces"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib"
export CUBRID_TMP=$WS/.git_ignored_dir/scratch/ws744/ta
mkdir -p $CUBRID_TMP; touch "$OUT/db/databases.txt"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
cd "$OUT/db/$DB"
if [ ! -f "$OUT/db/$DB/$DB" ]; then
  cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1 || { echo "ABORT: createdb"; exit 2; }
  "$CTL" start "$DB" > "$OUT/start0.out" 2>&1 || { echo "ABORT: start"; exit 2; }
  csql -u dba -i $T/routines.sql "$DB" > "$OUT/routines.out" 2>&1
  "$CTL" stop "$DB" > "$OUT/stop0.out" 2>&1; sleep 4
fi
one () {
  local name=$1; shift
  export CUBRID_TLA_TRACE_FILE="$OUT/$name.trace"; : > "$CUBRID_TLA_TRACE_FILE"
  "$CTL" start "$DB" > "$OUT/start-$name.out" 2>&1 || { echo "ABORT: start $name"; exit 2; }
  unset CUBRID_TLA_TRACE_FILE
  "$@" > "$OUT/$name.out" 2>&1
  "$CTL" stop "$DB" > "$OUT/stop-$name.out" 2>&1; sleep 4
  /usr/bin/grep TLATRACE "$OUT/$name.trace" > "$T/traces/$name.log"
  echo "  $name: $(wc -l < "$T/traces/$name.log") events: $(awk '{print $3,$5}' "$T/traces/$name.log" | sort | uniq -c | tr '\n' ' ')"
}
one nested csql -u dba -c "SELECT a7h (3) FROM db_root" $DB
one commit csql -u dba -c "CALL a7c ()" $DB
one caught csql -u dba -c "SELECT a7g (2) FROM db_root" $DB
one deep csql -u dba -c "SELECT a7r (20) FROM db_root" $DB
one two bash -c "csql -u dba -c 'SELECT a7f (2) FROM db_root' $DB & csql -u dba -c 'SELECT a7f (2) FROM db_root' $DB; wait"
