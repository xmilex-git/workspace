#!/bin/bash
# inlist-compare.sh <install> <tag>: the IN-list statements of inlist-sql.py through a CS-mode csql on a database of
# their own (#731). Writes queries.out (results, timings removed) and plans.out (;plan simple of the statements that
# must use an index) under .git_ignored_dir/scratch/ws731/cmp-<tag>/; diff two tags' queries.out to compare builds.
# CLAIM=<port claim> (default ws731s2). Restores the install's conf; one run per install at a time.
# MEMCHECK=1: system malloc in the server and glibc checks in the server and the tools.
set -u
INST=${1:?install}; TAG=${2:?tag}
[ "${MEMCHECK:-0}" = 1 ] && TAG=$TAG-mc
WS=/home/cubrid/dev/workspace
H=$WS/tools/fold-v2/harness/r731
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
CLAIM=${CLAIM:-ws731s2}; CONF=$WS/.git_ignored_dir/conf/$CLAIM.conf
PORT=$(sed -n 's/^cubrid_port_id=//p' "$CONF"); DB=c$PORT
OUT=$WS/.git_ignored_dir/scratch/ws731/cmp-$TAG; mkdir -p "$OUT/db"
cd "$OUT" || exit 2	# csql writes csql.err into the cwd: never the repo root
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$OUT/"
cleanup() {
  "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
  cubrid service stop > "$OUT/service-stop.out" 2>&1 < /dev/null; cp -p "$OUT/cubrid.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$CONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
if [ "${MEMCHECK:-0}" = 1 ]; then
  printf 'use_system_malloc=yes\n' >> "$INST/conf/cubrid.conf"
  export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
fi
for part in schema queries plans; do python3 -I $H/inlist-sql.py $part > "$OUT/$part.sql"; done
if [ ! -f "$OUT/db/databases.txt" ]; then
  (cd "$OUT/db" && cubrid createdb --db-volume-size=128M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
fi
"$CTL" start "$DB" > "$OUT/start.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start.out" || { echo "ABORT: start"; exit 2; }
SPID=$(pgrep -u "$USER" -f "cub_server $DB\$" | head -1)
csql -u dba -i "$OUT/schema.sql" "$DB" > "$OUT/schema.out" 2>&1
csql -u dba -i "$OUT/queries.sql" "$DB" 2>&1 | sed -E 's/\([0-9.]+ sec\)//g' > "$OUT/queries.out"
csql -u dba -i "$OUT/plans.sql" "$DB" 2>&1 | sed -E 's/\([0-9.]+ sec\)//g' > "$OUT/plans.out"
echo "TAG $TAG memcheck ${MEMCHECK:-0} fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12) server $([ "$SPID" = "$(pgrep -u "$USER" -f "cub_server $DB\$" | head -1)" ] && echo same || echo GONE)"
echo "results $(grep -c '<Result of' "$OUT/queries.out") errors $(grep -c -i 'ERROR' "$OUT/queries.out") index-scans $(grep -c -i 'index scan(' "$OUT/plans.out") of $(grep -c '<Result of' "$OUT/plans.out")"
