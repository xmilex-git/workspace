#!/bin/bash
# record.sh: runs of the instrumented build (cas-fold-v2 U2 + TLATRACE) for docs/tla/CBRD-27430-U2. One server
# start per run: the fault a run injects (CUBRID_TLA_FAULT) is the server's environment.
set -u
WS=/home/cubrid/dev/workspace; T=$WS/.git_ignored_dir/scratch/ws744/u2tla
INST=$HOME/optdebug/CUBRID-cf744tla
CTL=$WS/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=u2744; OUT=$T/run-$(date +%s); mkdir -p "$OUT/db/$DB" "$OUT/cwd" "$T/traces"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib" CUBRID_TMP=$WS/.git_ignored_dir/scratch/ws744/tu; mkdir -p $CUBRID_TMP; touch "$OUT/db/databases.txt"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
export CUBRID_TLA_TRACE_FILE="$OUT/trace.log"
cp "$INST/conf/cubrid.conf" "$OUT/inst.conf.bak"
cleanup() { "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/inst.conf.bak" "$INST/conf/cubrid.conf"; }
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws744db.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
csql -u dba -c "CREATE TABLE tt (a INT, b VARCHAR(200)); INSERT INTO tt SELECT ROWNUM, 'row' || ROWNUM || REPEAT('x', 100) FROM db_class a, db_class b, db_class c LIMIT ${ROWS:-330}" "$DB" > "$OUT/sql.out" 2>&1
"$CTL" stop "$DB" > "$OUT/stop0.out" 2>&1
printf 'dba.tt\n' > "$OUT/cls"
# one <name> <fault> [output dir setup]: start the server with the fault, unload the class with two extractors
one() {
  local name=$1 fault=$2 d="$OUT/ul-$1"; mkdir -p "$d"
  [ "${3:-}" = full ] && ln -s /dev/full "$d/${DB}_objects"
  : > "$OUT/trace.log"
  if [ -n "$fault" ]; then export CUBRID_TLA_FAULT=$fault; else unset CUBRID_TLA_FAULT; fi
  "$CTL" start "$DB" > "$OUT/start-$name.out" 2>&1 || { echo "ABORT: start $name"; exit 2; }
  (cd "$OUT/cwd" && timeout 120 cub_admin unloaddb -C -O "$d" --thread-count ${THR:-2} --use-request-pages ${PAGES:-1} -i "$OUT/cls" --input-class-only -d "$DB" > "$OUT/$name.out" 2>&1; echo "run $name rc=$? objects=$(stat -c %s "$d/${DB}_objects" 2>/dev/null)")
  "$CTL" stop "$DB" > "$OUT/stop-$name.out" 2>&1
  /usr/bin/grep TLATRACE "$OUT/trace.log" > "$T/traces/$name.log"
  echo "  $name: $(wc -l < "$T/traces/$name.log") events, areas $(/usr/bin/grep -c -E 'a=(SAdd|SSelf)$' "$T/traces/$name.log"), $(/usr/bin/grep -o 'a=[A-Za-z]* \(out\|ok\|err\)=[a-z0-9]*' "$T/traces/$name.log" | sort | uniq -c | awk '{printf "%s%s:%s ", $2, $3, $1}')"
}
if [ -n "${SELF:-}" ]; then
  # one extractor behind the fetch: the list fills and the session's thread prints areas itself
  one self ""
  one selferr sprint:2
elif [ -n "${MID:-}" ]; then
  # areas larger than a text buffer: blocks are queued while an area is printed
  one mid ""
  one midwerr wflush:3
else
  one ok ""
  one werr wflush:2
  one eprint eprint:2
  one fetch fetch:2
  one create create:2
  one wcreate wcreate:1
fi
echo "cores: $(ls $INST/log/coredump 2>/dev/null | wc -l); out $OUT"
