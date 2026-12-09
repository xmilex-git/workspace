#!/bin/bash
# smoke_u0.sh <install> <dbdir> <db> — map ticket #666 (U0): the admin utilities that became thin command tools
# (lockdb tranlist killtran plandump paramdump statdump acldb spacedb memmon changemode rkcheck). Every case runs
# the utility and prints its stdout, stderr and exit status as OBS lines with numbers, addresses and times
# replaced, so the same script on the install before the move (fat utilities over libcubridcs) is the baseline:
#   diff <(grep '^OBS' baseline.log) <(grep '^OBS' new.log)
# INFO lines are facts that are expected to differ (the libraries the tool maps). Rewrites the install's
# cubrid.conf and sets a DBA password for one phase; both are restored on exit.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/u0/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/u0666.conf}
mkdir -p "$OUT/cwd"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
PW_SET=0
cleanup() {
  [ "$PW_SET" = 1 ] && csql -u dba -p u0pw -c "ALTER USER dba PASSWORD ''" "$DB" > "$OUT/pw.restore" 2>&1
  pkill -P $$ > /dev/null 2>&1
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"
}
trap cleanup EXIT
# max_clients=10: case "full" fills every normal connection
sed -e 's/^max_clients=.*/max_clients=10/' "$SESSCONF" > "$OUT/session.conf"
echo 'enable_memory_monitoring=yes' >> "$OUT/session.conf"
(cd $WS && CONF=$OUT/session.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }

norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/0x[0-9a-fA-F]+/ADDR/g' -e 's/^\t(Mon|Tue|Wed|Thu|Fri|Sat|Sun) .*/\tTIMESTAMP/' -e 's/[0-9]+(\.[0-9]+)?/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g'; }
emit() { # <case> <stream> <file>
  norm < "$3" | /usr/bin/grep -v '^ *$' | sed "s/^/OBS $1 $2: /"
}
# run <case> <command...>: stdin is /dev/null unless STDIN names a file
run() {
  local c=$1; shift
  (cd "$OUT/cwd" && timeout ${TMO:-60} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"
}
file() { emit "$1" file "$2"; }	# an -o output file
bg_session() { # a csql that holds a row lock for <seconds>
  ( printf ';autocommit off\nINSERT INTO u0t VALUES (1);\n'; sleep "$1" ) | csql -u dba ${2:-} "$DB" > "$OUT/bg.$RANDOM" 2>&1 &
}
first_tran() { cubrid tranlist -s "$DB" 2>/dev/null | awk '$1 ~ /^[0-9]+\(/ || $1 ~ /^[0-9]+$/ {sub(/\(.*/, "", $1); print $1; exit}'; }

csql -u dba -c "DROP TABLE IF EXISTS u0t; CREATE TABLE u0t (a INT)" "$DB" > "$OUT/setup" 2>&1
bg_session 25; BG1=$!; sleep 2

run lock1 cubrid lockdb "$DB"
run lock2 cubrid lockdb --contention "$DB"
run lock3 cubrid lockdb -o "$OUT/lock3.file" "$DB"; file lock3 "$OUT/lock3.file"
run tran1 cubrid tranlist "$DB"
run tran2 cubrid tranlist -s "$DB"
run tran3 cubrid tranlist --sort-key=4 --reverse "$DB"
run tran4 cubrid tranlist --sort-key=99 "$DB"
run tran5 cubrid tranlist -f "$DB"
run kill1 cubrid killtran "$DB"
run kill2 cubrid killtran --query-exec-info "$DB"
run kill3 cubrid killtran --kill-transaction-index=9999 --force "$DB"
run kill4 cubrid killtran --kill-transaction-index=abc --force "$DB"
run kill5 cubrid killtran --kill-user-name=nobody_u0 "$DB"
run kill9 cubrid killtran --kill-transaction-index=1 --kill-user-name=x "$DB"
run kill10 cubrid killtran --dba-password=x "$DB"
IDX=$(first_tran); echo "INFO kill target index: ${IDX:-none}"
echo n > "$OUT/answer.n"; echo y > "$OUT/answer.y"
STDIN="$OUT/answer.n" run kill6 cubrid killtran --kill-transaction-index="$IDX" "$DB"
run kill6-after cubrid tranlist -s "$DB"
STDIN="$OUT/answer.y" run kill7 cubrid killtran --kill-transaction-index="$IDX" "$DB"
run kill7-after cubrid tranlist -s "$DB"
bg_session 20; sleep 2; IDX=$(first_tran)
run kill8 cubrid killtran --kill-transaction-index="$IDX" --force "$DB"
run kill8-after cubrid tranlist -s "$DB"

csql -u dba -c "SELECT COUNT(*) FROM u0t WHERE a > 0" "$DB" > "$OUT/plan.seed" 2>&1
run plan1 cubrid plandump "$DB"
run plan3 cubrid plandump -o "$OUT/plan3.file" "$DB"; file plan3 "$OUT/plan3.file"
run plan2 cubrid plandump -d "$DB"
run param1 cubrid paramdump "$DB"
run param2 cubrid paramdump -b "$DB"
run param3 cubrid paramdump -o "$OUT/param3.file" "$DB"; file param3 "$OUT/param3.file"
run stat1 cubrid statdump "$DB"
run stat2 cubrid statdump -s lock "$DB"
run stat3 cubrid statdump -o "$OUT/stat3.file" "$DB"; file stat3 "$OUT/stat3.file"
# SIGINT ends an interval statdump: the timestamps printed until then, and its exit status
(cd "$OUT/cwd" && timeout --preserve-status -s INT 4 cub_admin statdump -i 1 -s Num_data_page_fix "$DB" < /dev/null > "$OUT/stat4.out" 2> "$OUT/stat4.err"; echo $? > "$OUT/stat4.rc")
n=$(/usr/bin/grep -c -E '^.(Mon|Tue|Wed|Thu|Fri|Sat|Sun) ' "$OUT/stat4.out"); [ "$n" -ge 3 ] && n='3+'
echo "OBS stat4 timestamps: $n"; emit stat4 err "$OUT/stat4.err"; echo "OBS stat4 rc: $(cat "$OUT/stat4.rc")"
run acl1 cub_admin acldb "$DB"
run acl2 cub_admin acldb -r "$DB"
run space1 cubrid spacedb "$DB"
run space2 cubrid spacedb -s -p "$DB"
run space3 cubrid spacedb --size-unit=page "$DB"
run space4 cubrid spacedb -o "$OUT/space4.file" "$DB"; file space4 "$OUT/space4.file"
run space5 cubrid spacedb --size-unit=x "$DB"
# memmon lists the source files that allocated: only its head is the same for two builds
(cd "$OUT/cwd" && timeout 60 cubrid memmon "$DB" < /dev/null > "$OUT/mem1.full" 2> "$OUT/mem1.err"; echo $? > "$OUT/mem1.rc")
head -8 "$OUT/mem1.full" > "$OUT/mem1.out"; emit mem1 out "$OUT/mem1.out"; emit mem1 err "$OUT/mem1.err"
echo "OBS mem1 rc: $(cat "$OUT/mem1.rc") lines: $([ "$(wc -l < "$OUT/mem1.full")" -gt 20 ] && echo many || wc -l < "$OUT/mem1.full")"
run mem2 cubrid memmon -o "$OUT/mem2.file" "$DB"; echo "OBS mem2 file: $([ "$(wc -l < "$OUT/mem2.file")" -gt 20 ] && echo many || echo few)"
run chg1 cubrid changemode "$DB"
run chg2 cubrid changemode -m badmode "$DB"
run rk1 cub_admin rkcheck "$DB"
run rk2 cub_admin rkcheck -r "$DB"
ls "$INST"/log/*rkcheck*.list > /dev/null 2>&1 && echo "OBS rk list file: yes" || echo "OBS rk list file: no"
run err1 cubrid lockdb nodb_u0
run err2 cubrid lockdb
run err3 cubrid lockdb "$DB@localhost"
run err4 cubrid lockdb "$DB@$(hostname)"
TMO=30 run remote1 cubrid lockdb "$DB@192.0.2.1"	# expected to differ until the remote path exists

# the libraries a running tool maps
(cd "$OUT/cwd" && exec cub_admin statdump -i 1 "$DB" > "$OUT/maps.out" 2>&1 < /dev/null) & MP=$!; sleep 2
echo "INFO maps: libcubridcs=$(/usr/bin/grep -c 'libcubridcs' /proc/$MP/maps 2>/dev/null) libcubridsa=$(/usr/bin/grep -c 'libcubridsa' /proc/$MP/maps 2>/dev/null)"
# a second admin utility while one holds the admin connection
run admin2 cubrid lockdb -o /dev/null "$DB"
# the tool dies: its session and transaction go away
kill -9 $MP; wait $MP 2>/dev/null; sleep 2
run die-after cubrid tranlist -s "$DB"

# every normal connection taken: an admin utility still connects, a csql does not
for i in 1 2 3 4 5 6 7 8 9 10; do ( sleep 12 ) | csql -u dba "$DB" > "$OUT/fill.$i" 2>&1 & done; sleep 3
run full-csql csql -u dba -c "SELECT 1" "$DB"
run full-lock cubrid lockdb -o /dev/null "$DB"
run full-tran cubrid tranlist -s "$DB"
sleep 11

# DBA has a password: the utilities that ran without one still do, a given one is checked, killtran needs it to kill
csql -u dba -c "ALTER USER dba PASSWORD 'u0pw'" "$DB" > "$OUT/pw.set" 2>&1 && PW_SET=1
run pw-lock1 cubrid lockdb -o /dev/null "$DB"
run pw-lock2 cubrid lockdb -o /dev/null --dba-password=u0pw "$DB"
run pw-lock3 cubrid lockdb -o /dev/null --dba-password=wrong "$DB"
run pw-tran3 cubrid tranlist -s --dba-password=wrong "$DB"
run pw-kill1 cubrid killtran "$DB"
run pw-kill2 cubrid killtran --kill-transaction-index=9999 --force "$DB"
run pw-kill3 cubrid killtran --kill-transaction-index=9999 --force --dba-password=u0pw "$DB"
run pw-kill4 cubrid killtran --kill-transaction-index=9999 --force --dba-password=wrong "$DB"
run pw-rk cub_admin rkcheck "$DB"
csql -u dba -p u0pw -c "ALTER USER dba PASSWORD ''" "$DB" > "$OUT/pw.restore" 2>&1 && PW_SET=0

"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
run down1 cubrid lockdb "$DB"
run down2 cubrid tranlist "$DB"
run sa1 cubrid spacedb -S "$DB"
run sa2 cubrid paramdump -S "$DB"

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "INFO cores: $cores_before -> $cores_after"
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) sa $(sha256sum "$INST/lib/libcubridsa.so" | cut -c1-12)"
echo "INFO out: $OUT"
