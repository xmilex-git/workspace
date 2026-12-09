#!/bin/bash
# probe_self.sh <install> <tag>: default unloaddb -C of a 1M-row table, wall time and the sorted object file's sum
set -u
INST="$1"; TAG="$2"; DB=u2668
WS=/home/cubrid/dev/workspace; CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/fold-v2/u2/probe-$TAG; mkdir -p "$OUT/db/$DB" "$OUT/cwd"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cleanup() { "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"; }
trap cleanup EXIT
(cd $WS && CONF=${SESSCONF:-$WS/.git_ignored_dir/conf/u2668.conf} CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
if [ ! -f "$OUT/db/$DB/$DB" ]; then
  (cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=512M --log-volume-size=256M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  "$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
  csql -u dba -c "CREATE TABLE tt (a INT, b INT, c VARCHAR(200)); INSERT INTO tt SELECT ROWNUM, MOD(ROWNUM, 97), 'row' || ROWNUM || REPEAT('x', 60) FROM db_class a, db_class b, db_class c, db_class d LIMIT 1000000" "$DB" > "$OUT/sql.out" 2>&1
else
  "$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
fi
c0=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
for i in 1 2 3; do
  d="$OUT/ul-$i"; mkdir -p "$d"
  t0=$(date +%s%N)
  (cd "$OUT/cwd" && cub_admin unloaddb -C -O "$d" -d "$DB" > "$OUT/ul-$i.out" 2>&1); rc=$?
  t1=$(date +%s%N)
  echo "$TAG run $i rc=$rc ms=$(( (t1 - t0) / 1000000 )) lines=$(wc -l < "$d/${DB}_objects") sum=$(LC_ALL=C sort "$d/${DB}_objects" | md5sum | cut -c1-12)"
done
echo "$TAG cores $c0 -> $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2) fp $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) load $(cut -d' ' -f1-3 /proc/loadavg)"
