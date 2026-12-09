#!/bin/bash
# smoke_m659.sh <install> <dbdir> <db> — the merge of develop 81da1ce21e (map ticket #659): what the fold added on
# top of it. Local thin csql only (DIRECT_CONNECT), no broker. Rewrites the install's cubrid.conf, restores on exit.
# Cases: 1 an admin csql that writes on a standby (csql takes --sysadm from DBA only) registers from this host
#          (CBRD-28136: the fold boundary's proof carries the DBA group mark; without it -ER_AU_DBA_ONLY)
#        2 CREATE / DROP SENSITIVITY LABEL component statements reach sensitivity_label.cpp in the server library
#        3 a rollback of a schema change is seen by the same session's next statement (schema undo epoch per session)
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/m659/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/foldv2s0.conf}
mkdir -p "$OUT"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cleanup() { "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"; }
trap cleanup EXIT
(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }
PASS=0; FAIL=0
q() { o=$1; shift; timeout 60 csql "$@" "$DB" < /dev/null > "$OUT/$o" 2>&1; echo "rc=$?" >> "$OUT/$o"; sed "s/^/OBS $o: /" "$OUT/$o" | /usr/bin/grep -v '^OBS [^:]*: *$'; }
judge() { if [ "$2" = 0 ]; then echo "CASE $1 PASS"; PASS=$((PASS+1)); else echo "CASE $1 FAIL"; FAIL=$((FAIL+1)); fi; }

q c1-dba -u dba --sysadm --write-on-standby -c "SELECT 'dba-wos' FROM db_root"
/usr/bin/grep -q "dba-wos" "$OUT/c1-dba" && /usr/bin/grep -q 'rc=0' "$OUT/c1-dba"; judge 1 $?

q c2 -u dba -c "SELECT COUNT(*) FROM _db_sensitivity_label_grade; CREATE SENSITIVITY LABEL GRADE 'm659g' LEVEL 3; SELECT COUNT(*) FROM _db_sensitivity_label_grade; DROP SENSITIVITY LABEL GRADE 'm659g'; SELECT COUNT(*) FROM _db_sensitivity_label_grade"
/usr/bin/grep -q 'rc=0' "$OUT/c2" && [ "$(/usr/bin/grep -E '^ +[0-9]+ *$' "$OUT/c2" | tr -d ' \n')" = 010 ]; judge 2 $?

printf '%s\n' ';autocommit off' 'DROP TABLE IF EXISTS m659t;' 'CREATE TABLE m659t (a INT);' 'COMMIT;' "PREPARE s FROM 'SELECT COUNT(*) FROM m659t WHERE a = ?';" 'EXECUTE s USING 1;' 'ALTER TABLE m659t ADD COLUMN b INT;' 'EXECUTE s USING 1;' 'ROLLBACK;' 'EXECUTE s USING 1;' 'ALTER TABLE m659t ADD COLUMN c VARCHAR;' 'EXECUTE s USING 1;' 'COMMIT;' 'EXECUTE s USING 1;' 'DROP TABLE m659t;' 'COMMIT;' > "$OUT/c3.sql"
timeout 60 csql -u dba -i "$OUT/c3.sql" "$DB" > "$OUT/c3" 2>&1; echo "rc=$?" >> "$OUT/c3"; sed 's/^/OBS c3: /' "$OUT/c3" | /usr/bin/grep -v '^OBS c3: *$'
[ "$(/usr/bin/grep -c '^ *0 *$' "$OUT/c3")" = 5 ] && ! /usr/bin/grep -q 'ERROR' "$OUT/c3"; judge 3 $?

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
[ "$cores_after" = "$cores_before" ] || { echo "CORES $cores_before -> $cores_after"; FAIL=$((FAIL+1)); }
echo "FINGERPRINT: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"
echo "SMOKE_M659: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
