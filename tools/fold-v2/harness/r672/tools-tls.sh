#!/bin/bash
# tools-tls.sh <install> <dbdir> <db>: the thin command tools' sessions (DIRECT_CONNECT: csql, loaddb, unloaddb,
# compactdb, statdump, tranlist, plandump, paramdump, killtran) on one server with r672/tlsdiff.py attached for its whole
# life; appends to $TLSDIFF_OUT under "CASE tools".  Census input of #672 beside smoke-tls.sh (driver sessions).
set -u
INST=${1:?install}; DBDIR=${2:?dbdir}; DB=${3:?db}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws672/tools-tls; mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
"$CTL" start "$DB" > "$OUT/start.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start.out" || { echo "ABORT: start"; exit 2; }
gpid=""
for p in $(pgrep -x cub_server); do
  [ "$(readlink /proc/$p/exe 2>/dev/null)" = "$(readlink -f "$INST/bin/cub_server")" ] && grep -qx "$DB" <(tr '\0' '\n' < /proc/$p/cmdline) && gpid=$p
done
echo "CASE tools" >> "$TLSDIFF_OUT"
gdb -batch -nx -p "$gpid" -x $WS/tools/fold-v2/harness/r672/tlsdiff.py > "$OUT/gdb.out" 2>&1 &
for i in $(seq 1 120); do grep -q '^READY' "$OUT/gdb.out" 2>/dev/null && break; sleep 0.5; done
cd "$OUT"
run() { echo "== $*" >> "$OUT/tools.out"; "$@" >> "$OUT/tools.out" 2>&1 < /dev/null; echo "rc=$?" >> "$OUT/tools.out"; }
run csql -u dba -c "drop table if exists tl672; create table tl672 (a int primary key, b varchar(20)); insert into tl672 values (1, 'x'), (2, 'y')" "$DB"
run csql -u dba -c "set @v = 3; select @v + a from tl672 order by 1; select * from tl672 where b like 'x%'" "$DB"
run csql -u dba --no-auto-commit -c "update tl672 set b = 'z' where a = 1; rollback" "$DB"
run csql -u dba -c "select a from tl672 where a = (select max(a) from tl672)" "$DB"
run csql -u dba -c "select nonexistent from tl672" "$DB"
printf 'set system parameters '"'"'xasl_debug_dump=yes'"'"';\nselect count(*) from db_class;\n;plan detail\nselect * from tl672 t1, tl672 t2 where t1.a = t2.a;\n' > in.sql
run csql -u dba -i in.sql "$DB"
run cubrid unloaddb -u dba -O "$OUT" -i <(echo tl672) "$DB"
run cubrid unloaddb -u dba -O "$OUT" "$DB"
run csql -u dba -c "drop table tl672" "$DB"
run cubrid loaddb -C -u dba -s "$OUT/${DB}_schema" -d "$OUT/${DB}_objects" "$DB"
run cubrid statdump "$DB"
run cubrid tranlist -u dba "$DB"
run cubrid plandump "$DB"
run cubrid paramdump "$DB"
run cubrid killtran -q "$DB"
run cubrid compactdb -v "$DB"
run csql -u dba -c "select count(*) from tl672" "$DB"
"$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
wait
grep -c "^rc=0" "$OUT/tools.out"; grep "^rc=" "$OUT/tools.out" | sort | uniq -c
