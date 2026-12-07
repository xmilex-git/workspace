#!/bin/bash
# probe_checkdb.sh <install>: does `cubrid checkdb -C <db> <table>` drive the early release of a fastpath class entry?
set -u
INST=$1; DB=fpck
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/fp684/fold-v2/fp684/trace/out-ck-$(date +%s)
mkdir -p "$OUT/db/$DB"
export CUBRID_TLA_TRACE="$OUT/trace.log"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH"
cp "$INST/conf/cubrid.conf" "$OUT/"
trap '"$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/cubrid.conf" "$INST/conf/"' EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/scratch/fp684/conf/fp684.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=128M --log-volume-size=64M $DB en_US.utf8 < /dev/null > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: server start"; exit 2; }
csql -u dba $DB -c "create table ck_t (id int primary key, v int); insert into ck_t values (1, 1), (2, 2);" > "$OUT/csql.out" 2>&1
: > "$OUT/trace.log"
cubrid checkdb -C $DB dba.ck_t < /dev/null > "$OUT/checkdb.out" 2>&1; echo "checkdb rc=$?"
head -5 "$OUT/checkdb.out"
echo "events: $(/usr/bin/grep -o 'a=[A-Za-z0-9]*' "$OUT/trace.log" | sort | uniq -c | tr '\n' ' ')"
/usr/bin/grep -B3 -A6 'a=N2Add' "$OUT/trace.log" | head -30
echo "err lines: $(cat "$INST"/log/server/${DB}_*.err 2> /dev/null | /usr/bin/grep -c -i -E 'assert|fatal')"
