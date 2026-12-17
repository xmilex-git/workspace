#!/bin/bash
# record.sh: runs of the fetch-instrumented build (TLATRACE) for docs/tla/CBRD-27430-U2 UnloadFetch
set -u
WS=/home/cubrid/dev/workspace; T=$WS/.git_ignored_dir/scratch/ws744/ftla
INST=$HOME/optdebug/CUBRID-cf744tla
CTL=$WS/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=ufdb; OUT=$T/run; mkdir -p "$OUT/db/$DB" "$OUT/cwd" "$T/traces"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib" CUBRID_TMP=$WS/.git_ignored_dir/scratch/ws744/tf
mkdir -p $CUBRID_TMP; touch "$OUT/db/databases.txt"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
PAD=$(python3 -c "print(', '.join(\"MD5 (CONCAT (ROWNUM, '#%d'))\" % k for k in range(60)))")
if [ ! -f "$OUT/db/$DB/$DB" ]; then
  (cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=256M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  "$CTL" start "$DB" > "$OUT/start0.out" 2>&1 || { echo "ABORT: start"; exit 2; }
  csql -u dba -c "CREATE TABLE big (a INT, pad VARCHAR(2000)); INSERT INTO big SELECT ROWNUM, CONCAT ($PAD) FROM db_class a, db_class b, db_class c LIMIT ${ROWS:-6000}; CREATE TABLE small (a INT); INSERT INTO small VALUES (1), (2), (3); CREATE TABLE huge (a INT, pad VARCHAR(2000)); INSERT INTO huge SELECT ROWNUM, CONCAT ($PAD) FROM db_class a, db_class b, db_class c LIMIT ${HUGE:-60000};" "$DB" > "$OUT/sql.out" 2>&1
  "$CTL" stop "$DB" > "$OUT/stop0.out" 2>&1; sleep 4
fi
# one <name> <classes> <signal after seconds or ""> <extra unloaddb options>
one () {
  local name=$1 cls=$2 sig=$3; shift 3
  local d="$OUT/ul-$name"; rm -rf "$d"; mkdir -p "$d"; printf "$cls" > "$OUT/cls-$name"
  export CUBRID_TLA_TRACE_FILE="$OUT/$name.trace"; : > "$CUBRID_TLA_TRACE_FILE"
  "$CTL" start "$DB" > "$OUT/start-$name.out" 2>&1 || { echo "ABORT: start $name"; exit 2; }
  unset CUBRID_TLA_TRACE_FILE
  (cd "$OUT/cwd" && exec timeout 300 cub_admin unloaddb -C -O "$d" -i "$OUT/cls-$name" --input-class-only "$@" -d "$DB" > "$OUT/$name.out" 2>&1) &
  local pid=$!
  if [ -n "$sig" ]; then sleep "$sig"; kill -INT $(pgrep -P $pid) $pid; fi
  wait $pid; echo "run $name rc=$?"
  "$CTL" stop "$DB" > "$OUT/stop-$name.out" 2>&1; sleep 4
  /usr/bin/grep TLATRACE "$OUT/$name.trace" > "$T/traces/$name.log"
  echo "  $name: $(wc -l < "$T/traces/$name.log") events: $(awk '{print $3, $5}' "$T/traces/$name.log" | sed 's/f=[0-9]*//' | sort | uniq -c | tr -s ' ' | tr '\n' ' ')"
}
[ -z "${ONLY:-}" ] && one ok 'dba.big\n' "" --thread-count 16 --data-format 1 --use-request-pages 64
[ -z "${ONLY:-}" ] && one two 'dba.big\ndba.small\n' "" --thread-count 16 --data-format 1 --use-request-pages 64
one intr 'dba.huge\n' "${INTR:-1.5}" --thread-count 16 --data-format 1 --use-request-pages 64
echo "cores: $(ls $INST/log/coredump 2>/dev/null | wc -l)"
