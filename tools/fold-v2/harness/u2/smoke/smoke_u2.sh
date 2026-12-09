#!/bin/bash
# smoke_u2.sh <install> — map ticket #668 (U2): compactdb, loaddb and unloaddb as thin command tools. Every run
# creates its own database (u2668) under its output directory, so two runs start from the same state. Each case
# prints the utility's stdout, stderr, exit status and the files it made as OBS lines with numbers, addresses and
# times replaced; the same script on the install before the move (cas-fold-v2 218feba273, kept as
# <mode>/CUBRID-cas-fold-v2-u2base) is the baseline:
#   diff <(grep '^OBS' base.log) <(grep '^OBS' new.log)
# INFO lines are facts that are expected to differ. Rewrites the install's cubrid.conf; restored on exit.
# ONLY="cmp ld ul" runs some of the sections (the default is all).
set -u
INST="${1:?install}"; DB=u2668
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/u2/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/u2668.conf}
ONLY=" ${ONLY:-cmp ld ul} "
mkdir -p "$OUT/cwd" "$OUT/db/$DB"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cleanup() {
  pkill -P $$ > /dev/null 2>&1
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"
}
trap cleanup EXIT
cp "$SESSCONF" "$OUT/session.conf"
(cd $WS && CONF=$OUT/session.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }

norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/0x[0-9a-fA-F]+/ADDR/g' -e 's/(Mon|Tue|Wed|Thu|Fri|Sat|Sun) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +[0-9]+ [0-9:]+ [0-9]+/TIMESTAMP/g' -e 's/[0-9]+(\.[0-9]+)?/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g' -e 's/#{3,}/###/g'; }
emit() { # <case> <stream> <file>
  norm < "$3" | /usr/bin/grep -v '^ *$' | sed "s/^/OBS $1 $2: /"
}
# run <case> <command...>: stdin is /dev/null unless STDIN names a file
run() {
  local c=$1; shift
  (cd "$OUT/cwd" && timeout ${TMO:-90} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"
}
file() { [ -f "$2" ] && emit "$1" file "$2" || echo "OBS $1 file: (none)"; }	# a file a utility wrote
files() { echo "OBS $1 files: $(ls "$2" 2>/dev/null | norm | tr '\n' ' ')"; }	# the names in a directory
sql() { csql -u dba ${PW:+-p $PW} -c "$1" "$DB" >> "$OUT/sql.out" 2>&1; }
# q <case> <sql>: a query's rows, the numbers kept (what a load or a compaction left in the database)
q() { csql -u dba ${PW:+-p $PW} -l -c "$2" "$DB" 2>&1 | /usr/bin/grep -v -E "^ *\$|selected|===" | sed "s/^/OBS $1 rows: /"; }
errlog() { # the utility's own error log: is it there, is it empty
  local f="$INST/log/${DB}_$1.err"; echo "OBS $2 errlog: $([ -f "$f" ] && { [ -s "$f" ] && echo nonempty || echo empty; } || echo none)"
}
tran() { run "$1" cubrid tranlist -s "$DB"; }	# who is still connected
maps() { echo "INFO maps $1: libcubridcs=$(/usr/bin/grep -c 'libcubridcs' /proc/$2/maps 2>/dev/null) libcubridsa=$(/usr/bin/grep -c 'libcubridsa' /proc/$2/maps 2>/dev/null)"; }
# hold <seconds> <sql>: a transaction that keeps its locks for a while (background)
hold() { { printf '%s;\n' "$2"; sleep "$1"; } | csql -u dba ${PW:+-p $PW} --no-auto-commit "$DB" > "$OUT/hold.out" 2>&1 & }

sql "CREATE TABLE t1 (a INT PRIMARY KEY, b VARCHAR(10)); CREATE INDEX i1 ON t1 (b); CREATE TABLE t2 (a INT)"
sql "INSERT INTO t1 VALUES (1, 'a'), (2, 'b'), (3, 'c')"
sql "INSERT INTO t2 SELECT ROWNUM FROM db_class a, db_class b LIMIT 3000"
sql "CREATE USER u1; CREATE TABLE u1.t3 (a INT); INSERT INTO u1.t3 VALUES (1)"
sql "CREATE VIEW v1 AS SELECT * FROM t1"
echo "INFO setup errors: $(/usr/bin/grep -c -i 'error' "$OUT/sql.out")"

if [[ $ONLY == *" cmp "* ]]; then
# ---- compactdb
run cmp1 cubrid compactdb -C "$DB"; errlog compactdb cmp1
run cmp2 cubrid compactdb -C -v "$DB"
run cmp3 cubrid compactdb -C -v "$DB" dba.t1 dba.t2
run cmp4 cubrid compactdb -C -v "$DB" dba.nosuch u1.t3 dba.v1 dba.db_class
run cmp4b cubrid compactdb -C -v "$DB" t1
run cmp5 cubrid compactdb -C "$DB" "bad name"
printf 'dba.t1\ndba.t2\n' > "$OUT/classes.txt"; printf 'dba.t1\n\ndba.t2\n' > "$OUT/classes-blank.txt"; : > "$OUT/classes-empty.txt"
printf 'dba.t1\nbad name\n' > "$OUT/classes-bad.txt"; printf 'dba.nosuch\n  dba.t2  \n' > "$OUT/classes-nosuch.txt"
run cmp6 cubrid compactdb -C -v -i "$OUT/classes.txt" "$DB"
run cmp7 cubrid compactdb -C -v -i "$OUT/nofile.txt" "$DB"
run cmp8 cubrid compactdb -C -v -i "$OUT/classes-empty.txt" "$DB"
run cmp9 cubrid compactdb -C -v -i "$OUT/classes-blank.txt" "$DB"
run cmp10 cubrid compactdb -C -v -i "$OUT/classes-bad.txt" "$DB"
run cmp11 cubrid compactdb -C -v -i "$OUT/classes-nosuch.txt" "$DB"
run cmp12 cubrid compactdb -C -i "$OUT/classes.txt" "$DB" dba.t1
run cmp13 cubrid compactdb -C
for o in "-p 0" "-p 21" "-p 5" "--instance-lock-timeout 0" "--instance-lock-timeout 11" "--instance-lock-timeout 5" "--class-lock-timeout 0" "--class-lock-timeout 11" "--class-lock-timeout 5" "-p x"; do
  run "cmp14$(echo "$o" | tr -d ' ')" cubrid compactdb -C -v $o "$DB" dba.t1
done
# old representations and deleted rows to compact
sql "ALTER TABLE t2 ADD COLUMN c INT"; sql "DELETE FROM t2 WHERE a > 100"; sql "UPDATE t2 SET c = 1 WHERE a < 50"
run cmp15 cubrid compactdb -C -v "$DB" dba.t2
run cmp16 cubrid compactdb -C -v -d "$DB" dba.t2
q cmp16 "SELECT COUNT(*), SUM(a), SUM(c) FROM t2"
run cmp17 cubrid compactdb -C -v --standby "$DB" dba.t1
# a class another transaction holds: the compaction waits for the lock's timeout; a second compactdb meanwhile
hold 8 "ALTER TABLE t1 ADD COLUMN z INT"; sleep 2
(cd "$OUT/cwd" && cub_admin compactdb -v --class-lock-timeout 4 "$DB" dba.t1 > "$OUT/cmp18a.out" 2> "$OUT/cmp18a.err" < /dev/null; echo $? > "$OUT/cmp18a.rc") & sleep 1
run cmp18 cubrid compactdb -C -v "$DB" dba.t2
wait; emit cmp18a out "$OUT/cmp18a.out"; emit cmp18a err "$OUT/cmp18a.err"; echo "OBS cmp18a rc: $(cat "$OUT/cmp18a.rc")"
run cmp-err1 cubrid compactdb -C nodb_u2
run cmp-err2 cubrid compactdb -C "$DB@localhost" dba.t1
TMO=30 run cmp-remote cubrid compactdb -C "$DB@192.0.2.1"	# differs until the remote path exists (#682)
sql "ALTER USER dba PASSWORD 'u2pw'"; PW=u2pw
run cmp-pw-none cubrid compactdb -C "$DB" dba.t1
run cmp-pw-good cubrid compactdb -C --dba-password=u2pw "$DB" dba.t1
run cmp-pw-bad cubrid compactdb -C --dba-password=wrong "$DB" dba.t1
sql "ALTER USER dba PASSWORD ''"; PW=
# the tool is interrupted, then killed, while its compaction waits: the next one runs
hold 8 "ALTER TABLE t1 ADD COLUMN y INT"; sleep 2
(cd "$OUT/cwd" && timeout --preserve-status -s INT 2 cub_admin compactdb -v --class-lock-timeout 10 "$DB" dba.t1 < /dev/null > "$OUT/cmp19.out" 2> "$OUT/cmp19.err"; echo $? > "$OUT/cmp19.rc")
emit cmp19 out "$OUT/cmp19.out"; emit cmp19 err "$OUT/cmp19.err"; echo "OBS cmp19 rc: $(cat "$OUT/cmp19.rc")"
sleep 3; tran cmp19-after
run cmp19b cubrid compactdb -C -v "$DB" dba.t2
wait; hold 8 "ALTER TABLE t1 ADD COLUMN x INT"; sleep 2
(cd "$OUT/cwd" && exec cub_admin compactdb -v --class-lock-timeout 10 "$DB" dba.t1 > "$OUT/cmp20.out" 2>&1 < /dev/null) & MP=$!; sleep 2
maps compactdb $MP
kill -9 $MP; wait $MP 2>/dev/null; sleep 3; tran cmp20-killed; wait; sleep 6
tran cmp20-after
run cmp21 cubrid compactdb -C -v "$DB" dba.t1
q cmp21 "SELECT COUNT(*), SUM(a) FROM t1"
fi

if [[ $ONLY == *" ld "* ]]; then
# ---- loaddb
L="$OUT/ld"; mkdir -p "$L"
ldlog() { file "$1-log" "$OUT/cwd/${DB}_loaddb.log"; rm -f "$OUT/cwd/${DB}_loaddb.log"; }	# the log file of the run
ld() { local c=$1; shift; run "$c" cubrid loaddb -C "$@"; ldlog "$c"; }
cat > "$L/sch" <<'X'
CREATE TABLE lt1 (a INT PRIMARY KEY, b VARCHAR(20));
CREATE TABLE lt2 (a INT, c DATE, d VARCHAR(4000));
CREATE SERIAL ls1 START WITH 5;
CREATE TABLE lt3 (a INT, b VARCHAR(20));
X
printf 'CREATE INDEX li1 ON lt1 (b);\nCREATE INDEX li2 ON lt2 (a);\n' > "$L/idx"
printf 'CREATE TRIGGER ltr1 BEFORE INSERT ON lt2 EXECUTE REJECT;\n' > "$L/trg"
{ echo '%class [lt1] ([a] [b])'; for i in $(seq 1 3000); do echo "$i 'v$i'"; done
  echo '%class [lt2] ([a] [c] [d])'; for i in $(seq 1 1500); do echo "$i date '2020-01-02' 'x$i'"; done; } > "$L/obj"
ld ld1 -u dba -s "$L/sch" -i "$L/idx" -d "$L/obj" --trigger-file "$L/trg" "$DB"; errlog loaddb ld1
q ld1 "SELECT COUNT(*), SUM(a) FROM lt1 UNION ALL SELECT COUNT(*), SUM(a) FROM lt2"
q ld1 "SELECT class_name, index_name FROM db_index WHERE class_name LIKE 'lt%' ORDER BY 1, 2"
q ld1 "SELECT COUNT(*) FROM db_trigger; SELECT current_val FROM db_serial WHERE name = 'ls1'"
sql "DELETE FROM lt1; DELETE FROM lt2 WHERE a < 0"; sql "DROP TRIGGER ltr1"
ld ld2 -u dba -v -c 1000 -d "$L/obj" "$DB"
q ld2 "SELECT COUNT(*), SUM(a) FROM lt1 UNION ALL SELECT COUNT(*), SUM(a) FROM lt2"
ld ld3 -d "$L/obj" "$DB"			# no user: PUBLIC
ld ld4 -u u1 -d "$L/obj" "$DB"			# a user without the right to insert
printf "%%class [t3] ([a])\n7\n8\n" > "$L/obj-u1"
ld ld5 -u u1 -d "$L/obj-u1" "$DB"; q ld5 "SELECT COUNT(*), SUM(a) FROM u1.t3"
printf "11 'p'\n12 'q'\n" > "$L/obj-table"
ld ld6 -u dba --table lt3 -d "$L/obj-table" "$DB"; q ld6 "SELECT COUNT(*), SUM(a) FROM lt3"
ld ld7 -u dba --table nosuch -d "$L/obj-table" "$DB"
ld ld8 -u dba "$DB" "$L/obj-table"		# the object file as an argument: no class line
printf "%%class [lt3] ([a] [b])\n21 'r'\n" > "$L/obj-arg"
ld ld9 -u dba "$DB" "$L/obj-arg"; q ld9 "SELECT COUNT(*), SUM(a) FROM lt3"
# errors in the object file: a line that does not parse, a key twice, an unknown class and attribute
printf "%%class [lt3] ([a] [b])\n31 's'\n32 's' extra 'x\n33 't'\n" > "$L/obj-syntax"
ld ld10 -u dba -d "$L/obj-syntax" "$DB"; q ld10 "SELECT COUNT(*), SUM(a) FROM lt3"
printf "%%class [lt1] ([a] [b])\n5001 'k'\n5001 'k'\n5002 'k'\n" > "$L/obj-dup"
ld ld11 -u dba -d "$L/obj-dup" "$DB"; q ld11 "SELECT COUNT(*) FROM lt1 WHERE a > 5000"
printf -- "-670\n" > "$L/errctl"
ld ld12 -u dba -e "$L/errctl" -d "$L/obj-dup" "$DB"; q ld12 "SELECT COUNT(*) FROM lt1 WHERE a > 5000"
ld ld13 -u dba -e "$L/nofile" -d "$L/obj-dup" "$DB"
printf "%%class [nosuch] ([a])\n1\n" > "$L/obj-noclass"; printf "%%class [lt3] ([a] [zz])\n1 2\n" > "$L/obj-noattr"
ld ld14 -u dba -d "$L/obj-noclass" "$DB"
ld ld15 -u dba -d "$L/obj-noattr" "$DB"
ld ld16 -u dba --data-file-check-only -d "$L/obj-syntax" "$DB"
ld ld17 -u dba --data-file-check-only -d "$L/obj" "$DB"
ld ld18 -u dba --load-only -d "$L/obj-arg" "$DB"
ld ld19 -u dba --load-only --data-file-check-only -d "$L/obj-arg" "$DB"
ld ld20 -u dba --data-file-check-only -e "$L/errctl" -d "$L/obj-arg" "$DB"
# files that are not there
ld ld21 -u dba -d "$L/nofile" "$DB"
ld ld22 -u dba -s "$L/nofile" -d "$L/obj-arg" "$DB"
ld ld23 -u dba -i "$L/nofile" -d "$L/obj-arg" "$DB"
ld ld24 -u dba --trigger-file "$L/nofile" -d "$L/obj-arg" "$DB"
ld ld25 -u dba --ignore-class-file "$L/nofile" -d "$L/obj-arg" "$DB"
ld ld26 -u dba --schema-file-list "$L/nofile" "$DB"
# the classes to skip; a list of schema files, the files beside it
printf 'lt2\n' > "$L/ignore"; sql "DELETE FROM lt1"
ld ld27 -u dba -v --ignore-class-file "$L/ignore" -d "$L/obj" "$DB"
q ld27 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
printf 'CREATE TABLE lt4 (a INT);\n' > "$L/sch-a"; printf 'CREATE TABLE lt5 (a INT);\nCREATE VIEW lv5 AS SELECT * FROM lt5;\n' > "$L/sch-b"
printf 'sch-a\n\nsch-b\n' > "$L/schlist"; printf 'sch-a\nsch-none\n' > "$L/schlist-bad"; : > "$L/schlist-empty"
ld ld28 -u dba -v --schema-file-list "$L/schlist" "$DB"; q ld28 "SELECT class_name FROM db_class WHERE class_name IN ('lt4', 'lt5', 'lv5') ORDER BY 1"
ld ld29 -u dba --schema-file-list "$L/schlist-bad" "$DB"
ld ld30 -u dba --schema-file-list "$L/schlist-empty" "$DB"
ld ld31 -u dba --schema-file-list "$L/schlist" -s "$L/sch" "$DB"
# a schema file that fails at a line, and the restart from that line
printf 'CREATE TABLE lt6 (a INT);\nCREATE TABLE lt6 (a INT);\nCREATE TABLE lt7 (a INT);\n' > "$L/sch-err"
ld ld32 -u dba -v -s "$L/sch-err" "$DB"
ld ld33 -u dba -v -s "$L/sch-err:3" "$DB"; q ld33 "SELECT class_name FROM db_class WHERE class_name IN ('lt6', 'lt7') ORDER BY 1"
ld ld34 -u dba -s "$L/sch-err:9" "$DB"
printf 'CREATE INDEX li3 ON lt3 (a);\nCREATE INDEX li3 ON lt3 (a);\n' > "$L/idx-err"
ld ld35 -u dba -v -i "$L/idx-err" "$DB"
printf 'CREATE TRIGGER ltr2 BEFORE INSERT ON nosuch EXECUTE REJECT;\n' > "$L/trg-err"
ld ld36 -u dba -i "$L/idx" --trigger-file "$L/trg-err" "$DB"
# the options of a load
sql "DELETE FROM lt1; DELETE FROM lt2"
ld ld37 -u dba --no-statistics --no-oid --estimated-size 1000 -c 500 -d "$L/obj" "$DB"; q ld37 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
sql "DELETE FROM lt1; DELETE FROM lt2"
ld ld38 -u dba --no-logging -d "$L/obj" "$DB"; q ld38 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
sql "DROP INDEX li1 ON lt1; DROP INDEX li2 ON lt2"
ld ld39 -u dba -v --no-logging-index -i "$L/idx" "$DB"; q ld39 "SELECT COUNT(*) FROM lt1 WHERE b > 'v2'"
printf 'CREATE TABLE lt8 (a INT, b INT);\n' > "$L/sch-cmp"
ld ld40 -u dba --compare-storage-order -s "$L/sch-cmp" "$DB"
printf 'CREATE TABLE lt9 (a INT);\n' > "$L/sch-nous"; printf "%%class [lt9] ([a])\n1\n" > "$L/obj-nous"
ld ld41 -u dba --no-user-specified-name -v -s "$L/sch-nous" -d "$L/obj-nous" "$DB"; q ld41 "SELECT COUNT(*) FROM lt9"
ld ld42 -u dba -c 0 -d "$L/obj-arg" "$DB"
ld ld43 -u dba -c x -d "$L/obj-arg" "$DB"
run ld44 cubrid loaddb -C; run ld45 cubrid loaddb -C -u dba "$DB"; ld ld46 -u dba -d "$L/obj-arg" "$DB" "$L/obj-table"
ld ld47 -u nosuch -d "$L/obj-arg" "$DB"
# a long line, and a file without a last new line
{ echo '%class [lt2] ([a] [c] [d])'; printf "9001 date '2020-01-02' '%s'\n" "$(head -c 3500 /dev/zero | tr '\0' 'z')"; printf "9002 date '2020-01-02' 'e'"; } > "$L/obj-long"
ld ld48 -u dba -d "$L/obj-long" "$DB"; q ld48 "SELECT a, LENGTH(d) FROM lt2 WHERE a > 9000 ORDER BY a"
# relative paths are the directory's the tool runs in, and the messages name the files as they were typed
sql "DELETE FROM lt3"
(cd "$L" && timeout 90 cubrid loaddb -C -u dba -v -s sch-err:3 -i idx-err -d obj-arg --ignore-class-file ignore -e errctl "$DB" > "$OUT/ld53.out" 2> "$OUT/ld53.err" < /dev/null; echo $? > "$OUT/ld53.rc")
emit ld53 out "$OUT/ld53.out"; emit ld53 err "$OUT/ld53.err"; echo "OBS ld53 rc: $(cat "$OUT/ld53.rc")"; file ld53-log "$L/${DB}_loaddb.log"; rm -f "$L/${DB}_loaddb.log"
(cd "$L" && timeout 90 cubrid loaddb -C -u dba --schema-file-list schlist-bad "$DB" > "$OUT/ld54.out" 2> "$OUT/ld54.err" < /dev/null; echo $? > "$OUT/ld54.rc")
emit ld54 out "$OUT/ld54.out"; emit ld54 err "$OUT/ld54.err"; echo "OBS ld54 rc: $(cat "$OUT/ld54.rc")"; rm -f "$L/${DB}_loaddb.log"
q ld53 "SELECT COUNT(*), SUM(a) FROM lt3"
# two loads at once
{ echo '%class [lt4] ([a])'; seq 1 20000; } > "$L/obj-big4"; { echo '%class [lt5] ([a])'; seq 1 20000; } > "$L/obj-big5"
(cd "$OUT/cwd" && mkdir -p two && cd two && cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-big4" "$DB" > "$OUT/ld49a.out" 2> "$OUT/ld49a.err" < /dev/null; echo $? > "$OUT/ld49a.rc") &
run ld49 cubrid loaddb -C -u dba -c 1000 -d "$L/obj-big5" "$DB"; rm -f "$OUT/cwd/${DB}_loaddb.log"
wait; emit ld49a out "$OUT/ld49a.out"; emit ld49a err "$OUT/ld49a.err"; echo "OBS ld49a rc: $(cat "$OUT/ld49a.rc")"
q ld49 "SELECT COUNT(*), SUM(a) FROM lt4 UNION ALL SELECT COUNT(*), SUM(a) FROM lt5"
# a password
sql "ALTER USER dba PASSWORD 'u2pw'"; PW=u2pw
ld ld-pw-none -u dba -d "$L/obj-arg" "$DB"
ld ld-pw-good -u dba -p u2pw -d "$L/obj-arg" "$DB"
ld ld-pw-bad -u dba -p wrong -d "$L/obj-arg" "$DB"
sql "ALTER USER dba PASSWORD ''"; PW=
ld ld-err1 -u dba -d "$L/obj-arg" nodb_u2
ld ld-err2 -u dba -d "$L/obj-arg" "$DB@localhost"
TMO=30 ld ld-remote -u dba -d "$L/obj-arg" "$DB@192.0.2.1"	# differs until the remote path exists (#682)
# the tool is interrupted, then killed, in the middle of a load: what was committed stays, the session ends
{ echo '%class [lt8] ([a] [b])'; seq 1 3000000 | awk '{ print $1, $1 }'; } > "$L/obj-huge"
(cd "$OUT/cwd" && timeout --preserve-status -s INT 2 cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-huge" "$DB" < /dev/null > "$OUT/ld50.out" 2> "$OUT/ld50.err"; echo $? > "$OUT/ld50.rc")
emit ld50 out "$OUT/ld50.out"; emit ld50 err "$OUT/ld50.err"; echo "OBS ld50 rc: $(cat "$OUT/ld50.rc")"
sleep 3; tran ld50-after
echo "OBS ld50 rows: $(csql -u dba -l -c "SELECT CASE WHEN COUNT(*) BETWEEN 1 AND 2999999 THEN 'some' ELSE 'all or none' END FROM lt8" "$DB" 2>&1 | /usr/bin/grep -c some)"
(cd "$OUT/cwd" && exec cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-huge" "$DB" > "$OUT/ld51.out" 2>&1 < /dev/null) & MP=$!; sleep 2
maps loaddb $MP
kill -9 $MP; wait $MP 2>/dev/null; sleep 5; tran ld51-after
rm -f "$OUT/cwd/${DB}_loaddb.log"
ld ld52 -u dba -d "$L/obj-arg" "$DB"
# how far the two stopped loads got depends on the moment: what they left is not carried into the next section
sql "TRUNCATE TABLE lt8"
fi

if [[ $ONLY == *" ul "* ]]; then
# ---- unloaddb
U="$OUT/ul"; mkdir -p "$U"
# uldir <case> <dir>: the files an unload wrote, each with its checksum (and that of its sorted lines: the rows of
# a class may come in another order), and the text of the small ones
# what differs from run to run: the log's LSA, the salt of a password
ulmask() { sed -E -e 's/^LSA : .*/LSA : N N/' -e "s/(set_password_encoded[a-z0-9_]*\]\(')[^']*/\1HEX/"; }
# midway <file>: wait until an unload has written 5 MB of it
midway() { local i; for i in $(seq 1 400); do [ "$(stat -c %s "$1" 2>/dev/null || echo 0)" -gt 5000000 ] && return 0; sleep 0.02; done; echo "INFO midway: $1 did not grow"; }
uldir() {
  local c=$1 d=$2 f
  files "$c" "$d"
  for f in $(ls "$d" 2>/dev/null | sort); do
    case $f in
      *_objects*) [ -n "${BINARY:-}" ] && echo "OBS $c sum $f: $([ "$BINARY" = 1 ] && echo "bytes $(stat -c %s "$d/$f") ")mode $(stat -c %a "$d/$f")" || echo "OBS $c sum $f: sorted $(ulmask < "$d/$f" | LC_ALL=C sort | md5sum | cut -c1-12) bytes $(stat -c %s "$d/$f") mode $(stat -c %a "$d/$f")" ;;
      *) echo "OBS $c sum $f: $(ulmask < "$d/$f" | md5sum | cut -c1-12) sorted $(ulmask < "$d/$f" | LC_ALL=C sort | md5sum | cut -c1-12) bytes $(ulmask < "$d/$f" | wc -c) mode $(stat -c %a "$d/$f")" ;;
    esac
    case $f in *_objects*|*.bin) ;; *) [ "$(stat -c %s "$d/$f")" -lt 20000 ] && ulmask < "$d/$f" | sed "s/^/OBS $c text $f: /" | /usr/bin/grep -v ': *$' ;; esac
  done
}
ul() { local c=$1; shift; mkdir -p "$U/$c"; run "$c" cubrid unloaddb -C -O "$U/$c" "$@"; uldir "$c" "$U/$c"; }
sql "CREATE TABLE ut1 (a INT AUTO_INCREMENT PRIMARY KEY, b VARCHAR(100), c DATE, d DATETIME, e NUMERIC(10,2), f BIT VARYING(64), g SET(INT), h ENUM('x','y'), j DOUBLE, k CHAR(5), l BIGINT)"
sql "INSERT INTO ut1 (b, c, d, e, f, g, h, j, k, l) VALUES ('it''s \"q\" \\\\ back', DATE '2020-02-03', DATETIME '2020-02-03 04:05:06.789', 12.34, X'ABCD', {1,2,3}, 'y', 1.5e10, 'ab', 9007199254740993), (NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL), ('multi
line', DATE '1999-12-31', DATETIME '1999-12-31 23:59:59', -0.01, B'101', {}, 'x', -0.0, '', -1)"
sql "CREATE TABLE ut2 (a INT, b VARCHAR(20), FOREIGN KEY (a) REFERENCES ut1 (a)); CREATE INDEX ui2 ON ut2 (b DESC); CREATE UNIQUE INDEX ui3 ON ut2 (a, b)"
sql "INSERT INTO ut2 VALUES (1, 'one'), (2, NULL), (3, 'three')"
sql "CREATE TABLE ut3 (a INT, b VARCHAR(50)) PARTITION BY HASH (a) PARTITIONS 3"
sql "INSERT INTO ut3 SELECT ROWNUM, 'r' || ROWNUM FROM db_class a, db_class b LIMIT 5000"
sql "CREATE TRIGGER utr1 BEFORE UPDATE ON ut2 EXECUTE REJECT; CREATE SERIAL us1 START WITH 100; CREATE VIEW uv1 AS SELECT a, b FROM ut1 WHERE a > 0"
sql "CREATE TABLE u1.ut4 (a INT, b VARCHAR(10)); INSERT INTO u1.ut4 VALUES (1, 'u'); GRANT SELECT ON ut2 TO u1"
sql "CREATE OR REPLACE FUNCTION uf1 (a INT) RETURN INT AS BEGIN RETURN a + 1; END"
echo "INFO ul setup errors: $(/usr/bin/grep -c -i 'error' "$OUT/sql.out")"
ul ul1 "$DB"; errlog unloaddb ul1
ul ul2 -s "$DB"
ul ul3 -d "$DB"
ul ul4 -v "$DB"
printf 'dba.ut1\ndba.ut3\n' > "$U/classes"; printf 'dba.ut2\n' > "$U/classes2"; printf 'dba.nosuch\n' > "$U/classes-bad"; : > "$U/classes-empty"
ul ul5 -i "$U/classes" "$DB"
ul ul6 -i "$U/classes" --input-class-only "$DB"
ul ul7 -i "$U/classes2" --include-reference "$DB"
ul ul8 -i "$U/classes2" --input-class-only --include-reference "$DB"
ul ul9 -i "$U/classes-bad" "$DB"
ul ul10 -i "$U/classes-empty" "$DB"
ul ul11 -i "$U/nofile" "$DB"
ul ul12 --datafile-per-class "$DB"
ul ul13 --output-prefix pfx "$DB"
ul ul14 --split-schema-files "$DB"
ul ul15 -u u1 "$DB"
ul ul16 -u u1 --as-dba "$DB"
ul ul17 --as-dba "$DB"
ul ul18 --keep-storage-order -s "$DB"
ul ul19 --latest-image -d "$DB"
ul ul20 --estimated-size 100 --cached-pages 10 -d "$DB"
ul ul21 --cached-pages 0 -d "$DB"
ul ul22 --hash-file "$U/hashfile" -d "$DB"; echo "OBS ul22 hashfile: $([ -e "$U/hashfile" ] && echo left || echo none)"
ul ul23 --use-string-buffer -1 "$DB"
ul ul24 --use-string-buffer 4000 --use-request-pages 10 -d "$DB"
ul ul25 --use-request-pages 2000 "$DB"
BINARY=1 ul ul26 --data-format 1 -d "$DB"
BINARY=2 ul ul27 --data-format 2 -d "$DB"
ul ul28 --data-format 9 "$DB"
ul ul29 --sampling-test 10 -d "$DB"
ul ul30 -v --enhanced-estimates -d "$DB"
ul ul31 --thread-count 200 "$DB"
mkdir -p "$U/ul32"; run ul32 cubrid unloaddb -C -O "$U/ul32" --thread-count 4 -d "$DB"	# the rows of a class in any order
files ul32 "$U/ul32"; for f in $(ls "$U/ul32" | sort); do echo "OBS ul32 sorted $f: $(ulmask < "$U/ul32/$f" | LC_ALL=C sort | md5sum | cut -c1-12) bytes $(ulmask < "$U/ul32/$f" | wc -c)"; done
# two processes that share the pages of the classes
mkdir -p "$U/ul33a" "$U/ul33b"
(cd "$OUT/cwd" && cub_admin unloaddb -C -O "$U/ul33a" --process 1/2 -d "$DB" > "$OUT/ul33a.out" 2> "$OUT/ul33a.err" < /dev/null; echo $? > "$OUT/ul33a.rc") &
run ul33b cubrid unloaddb -C -O "$U/ul33b" --process 2/2 -d "$DB"
wait; emit ul33a out "$OUT/ul33a.out"; emit ul33a err "$OUT/ul33a.err"; echo "OBS ul33a rc: $(cat "$OUT/ul33a.rc")"
files ul33a "$U/ul33a"; files ul33b "$U/ul33b"
echo "OBS ul33 rows: $(cat "$U/ul33a"/*_objects "$U/ul33b"/*_objects 2>/dev/null | LC_ALL=C sort | md5sum | cut -c1-12) lines $(cat "$U/ul33a"/*_objects "$U/ul33b"/*_objects 2>/dev/null | wc -l)"
ul ul34 --process 3/2 "$DB"
ul ul35 --process x "$DB"
run ul36 cubrid unloaddb -C -O "$U/nodir" "$DB"
(cd "$OUT/cwd" && mkdir -p rel && cd rel && timeout 90 cub_admin unloaddb -C "$DB" > "$OUT/ul37.out" 2> "$OUT/ul37.err" < /dev/null; echo $? > "$OUT/ul37.rc")	# no output path: the directory it runs in
emit ul37 out "$OUT/ul37.out"; emit ul37 err "$OUT/ul37.err"; echo "OBS ul37 rc: $(cat "$OUT/ul37.rc")"; uldir ul37 "$OUT/cwd/rel"
run ul38 cubrid unloaddb -C; run ul39 cubrid unloaddb -C "$DB" extra
mkdir -p "$U/ro" && chmod 555 "$U/ro"; run ul40 cubrid unloaddb -C -O "$U/ro" "$DB"; chmod 755 "$U/ro"; files ul40 "$U/ro"
# relative paths are the directory's the tool runs in; a new file takes the mode the tool's umask allows
mkdir -p "$U/rel/out" "$U/um"; cp "$U/classes2" "$U/rel/cls"
(cd "$U/rel" && timeout 90 cubrid unloaddb -C -O out -i cls --input-class-only --hash-file hf "$DB" > "$OUT/ul41.out" 2> "$OUT/ul41.err" < /dev/null; echo $? > "$OUT/ul41.rc")
emit ul41 out "$OUT/ul41.out"; emit ul41 err "$OUT/ul41.err"; echo "OBS ul41 rc: $(cat "$OUT/ul41.rc")"; uldir ul41 "$U/rel/out"; files ul41-dir "$U/rel"
(cd "$U/rel" && timeout 90 cubrid unloaddb -C -O nodir -i nocls "$DB" > "$OUT/ul42.out" 2> "$OUT/ul42.err" < /dev/null; echo $? > "$OUT/ul42.rc")
emit ul42 out "$OUT/ul42.out"; emit ul42 err "$OUT/ul42.err"; echo "OBS ul42 rc: $(cat "$OUT/ul42.rc")"
(umask 027; cd "$OUT/cwd" && timeout 90 cubrid unloaddb -C -O "$U/um" --datafile-per-class --split-schema-files "$DB" > "$OUT/ul43.out" 2> "$OUT/ul43.err" < /dev/null; echo $? > "$OUT/ul43.rc")
emit ul43 out "$OUT/ul43.out"; emit ul43 err "$OUT/ul43.err"; echo "OBS ul43 rc: $(cat "$OUT/ul43.rc")"; echo "OBS ul43 modes: $(stat -c '%a' "$U/um"/* | sort | uniq -c | tr '\n' ' ')"
(umask 027; cd "$OUT/cwd" && timeout 90 cubrid unloaddb -C -O "$U/um" "$DB" > /dev/null 2>&1); echo "OBS ul44 modes of files that were there: $(stat -c '%a' "$U/um"/* | sort | uniq -c | tr '\n' ' ')"
# (a binary file's rows are not lines: ul26 and ul27 are compared by size here and by what they load below)
# what was unloaded loads again: text, binary and compressed
for fmt in 0 1 2; do
  mkdir -p "$U/rt$fmt"; run ul-rt$fmt-unload cubrid unloaddb -C -O "$U/rt$fmt" --data-format $fmt -i "$U/classes" --input-class-only "$DB"
  sql "DELETE FROM ut3; DELETE FROM ut2; DELETE FROM ut1"
  run ul-rt$fmt-load cubrid loaddb -C -u dba -d "$U/rt$fmt/${DB}_objects" "$DB"; rm -f "$OUT/cwd/${DB}_loaddb.log"
  q ul-rt$fmt "SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut3 UNION ALL SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut1"
  q ul-rt$fmt "SELECT a, b, c, d, e, f, g, h, j, k, l FROM ut1 ORDER BY a"
done
sql "INSERT INTO ut2 VALUES (1, 'one'), (2, NULL), (3, 'three')"
sql "ALTER USER dba PASSWORD 'u2pw'"; PW=u2pw
ul ul-pw-none -s "$DB"
ul ul-pw-good -s -p u2pw "$DB"
ul ul-pw-bad -s -p wrong "$DB"
ul ul-pw-user -s -u u1 "$DB"
sql "ALTER USER dba PASSWORD ''"; PW=
ul ul-err1 nodb_u2
ul ul-err2 -s "$DB@localhost"
TMO=30 ul ul-remote -s "$DB@192.0.2.1"	# differs until the remote path exists (#682)
ul ul-user-bad -u nosuch "$DB"
# the tool is interrupted, then killed, in the middle of an unload: the session ends, no scratch file is left
sql "CREATE TABLE ut5 (a INT, b VARCHAR(200))"
for i in 1 2 3 4; do sql "INSERT INTO ut5 SELECT ROWNUM, 'row' || ROWNUM || REPEAT('x', 150) FROM db_class a, db_class b, db_class c LIMIT 200000"; done
tmp_before=$(ls /tmp "$INST/tmp" 2>/dev/null | /usr/bin/grep -c fhash_)
mkdir -p "$U/int1" "$U/int2"
(cd "$OUT/cwd" && exec cub_admin unloaddb -C -O "$U/int1" -d "$DB" < /dev/null > "$OUT/ul50.out" 2> "$OUT/ul50.err") & MP=$!
midway "$U/int1/${DB}_objects"; kill -INT $MP; wait $MP; echo $? > "$OUT/ul50.rc"
emit ul50 out "$OUT/ul50.out"; emit ul50 err "$OUT/ul50.err"; echo "OBS ul50 rc: $(cat "$OUT/ul50.rc")"; files ul50 "$U/int1"
echo "OBS ul50 objects file: $([ "$(stat -c %s "$U/int1/${DB}_objects")" -lt 142388773 ] && echo partial || echo whole)"
sleep 3; tran ul50-after
(cd "$OUT/cwd" && exec cub_admin unloaddb -C -O "$U/int2" -d "$DB" > "$OUT/ul51.out" 2>&1 < /dev/null) & MP=$!
midway "$U/int2/${DB}_objects"; maps unloaddb $MP
kill -9 $MP; wait $MP 2>/dev/null; sleep 5; tran ul51-after
echo "OBS ul51 objects file: $([ "$(stat -c %s "$U/int2/${DB}_objects")" -lt 142388773 ] && echo partial || echo whole)"
echo "OBS ul51 scratch files: $(( $(ls /tmp "$INST/tmp" 2>/dev/null | /usr/bin/grep -c fhash_) - tmp_before ))"
ul ul52 -i "$U/classes2" --input-class-only "$DB"
# extractor threads (--thread-count): the rows of a class come in any order, so the sorted lines are compared
ult() { local c=$1; shift; mkdir -p "$U/$c"; run "$c" cubrid unloaddb -C -O "$U/$c" "$@"; uldir "$c" "$U/$c"; }
# left: the extractor and writer threads the server still has (it names them; before the move they were the tool's)
left() { cat /proc/$(ps -u "$USER" -o pid=,args= | awk -v d="$DB" '$2 ~ /cub_server$/ && $3 == d { print $1 }')/task/*/comm 2>/dev/null | /usr/bin/grep -c '^unload_'; }
sthreads() { echo 0; }
ult ul60 --thread-count 4 -d "$DB"
th1=$(sthreads)
ult ul61 --thread-count 4 -d "$DB"
echo "OBS ul61 server threads left by a run: $(left)"
ult ul62 --thread-count 2 --datafile-per-class "$DB"
# compressed blocks are cut where the threads' timing puts them: the file is compared by what it loads
mkdir -p "$U/ul63"; run ul63 cubrid unloaddb -C -O "$U/ul63" --thread-count 3 --data-format 2 -i "$U/classes" --input-class-only -d "$DB"; files ul63 "$U/ul63"
sql "DELETE FROM ut3; DELETE FROM ut2; DELETE FROM ut1"
run ul63-load cubrid loaddb -C -u dba -d "$U/ul63/${DB}_objects" "$DB"; rm -f "$OUT/cwd/${DB}_loaddb.log"
q ul63 "SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut3 UNION ALL SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut1"
q ul63 "SELECT a, b, c, d, e, f, g, h, j, k, l FROM ut1 ORDER BY a"
sql "INSERT INTO ut2 VALUES (1, 'one'), (2, NULL), (3, 'three')"
ult ul64 --thread-count 8 -i "$U/classes" --input-class-only -d "$DB"
ult ul65 --thread-count 1 --use-request-pages 3 --use-string-buffer 100 -d "$DB"
mkdir -p "$U/ul66"; (cd "$OUT/cwd" && timeout 120 cub_admin unloaddb -C -O "$U/ul66" --thread-count 4 -v -d "$DB" > "$OUT/ul66.out" 2> "$OUT/ul66.err" < /dev/null; echo $? > "$OUT/ul66.rc")
emit ul66 err "$OUT/ul66.err"; echo "OBS ul66 rc: $(cat "$OUT/ul66.rc") gauge lines: $([ "$(/usr/bin/grep -c '%' "$OUT/ul66.out")" -gt 3 ] && echo some || echo none)"; uldir ul66 "$U/ul66"
mkdir -p "$U/ul67"; run ul67 cubrid unloaddb -C -O "$U/ul67" --thread-count 4 --sampling-test 100 -d "$DB"; files ul67 "$U/ul67"
# two processes, each with extractor threads
mkdir -p "$U/ul68a" "$U/ul68b"
(cd "$OUT/cwd" && cub_admin unloaddb -C -O "$U/ul68a" --process 1/2 --thread-count 3 -d "$DB" > "$OUT/ul68a.out" 2> "$OUT/ul68a.err" < /dev/null; echo $? > "$OUT/ul68a.rc") &
run ul68b cubrid unloaddb -C -O "$U/ul68b" --process 2/2 --thread-count 3 -d "$DB"
wait; emit ul68a out "$OUT/ul68a.out"; emit ul68a err "$OUT/ul68a.err"; echo "OBS ul68a rc: $(cat "$OUT/ul68a.rc")"
echo "OBS ul68 rows: $(cat "$U/ul68a"/*_objects "$U/ul68b"/*_objects 2>/dev/null | LC_ALL=C sort | md5sum | cut -c1-12) lines $(cat "$U/ul68a"/*_objects "$U/ul68b"/*_objects 2>/dev/null | wc -l)"
# the tool is killed in the middle of an unload with extractor threads: the session and its threads end
th1=$(sthreads); mkdir -p "$U/int3" "$U/int4"
(cd "$OUT/cwd" && exec cub_admin unloaddb -C -O "$U/int3" --thread-count 4 -d "$DB" > "$OUT/ul69.out" 2>&1 < /dev/null) & MP=$!
midway "$U/int3/${DB}_objects"; kill -9 $MP; wait $MP 2>/dev/null; sleep 5; tran ul69-after
echo "OBS ul69 objects file: $([ "$(stat -c %s "$U/int3/${DB}_objects")" -lt 142388773 ] && echo partial || echo whole) server threads left: $(left)"
(cd "$OUT/cwd" && exec cub_admin unloaddb -C -O "$U/int4" --thread-count 4 -d "$DB" < /dev/null > "$OUT/ul70.out" 2> "$OUT/ul70.err") & MP=$!
midway "$U/int4/${DB}_objects"; kill -INT $MP; wait $MP; echo $? > "$OUT/ul70.rc"; sleep 3; tran ul70-after
emit ul70 out "$OUT/ul70.out"; emit ul70 err "$OUT/ul70.err"; echo "OBS ul70 rc: $(cat "$OUT/ul70.rc") server threads left: $(left)"
# an object file that cannot be written while the threads run
mkdir -p "$U/full"; ln -s /dev/full "$U/full/${DB}_objects"
run ul71 cubrid unloaddb -C -O "$U/full" --thread-count 4 -d "$DB"; echo "OBS ul71 server threads left: $(left)"
ult ul72 --thread-count 4 -i "$U/classes2" --input-class-only "$DB"
fi

"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
if [[ $ONLY == *" cmp "* ]]; then
run cmp-down cubrid compactdb -C "$DB"
run cmp-sa cubrid compactdb -S -v "$DB" dba.t1	# standalone runs are not touched by the move
fi
if [[ $ONLY == *" ld "* ]]; then
run ld-down cubrid loaddb -C -u dba -d "$OUT/ld/obj-arg" "$DB"; rm -f "$OUT/cwd/${DB}_loaddb.log"
run ld-sa cubrid loaddb -S -u dba -d "$OUT/ld/obj-arg" "$DB"	# standalone runs are not touched by the move
fi
if [[ $ONLY == *" ul "* ]]; then
mkdir -p "$OUT/ul/down" "$OUT/ul/sa"
run ul-down cubrid unloaddb -C -O "$OUT/ul/down" "$DB"
run ul-sa cubrid unloaddb -S -O "$OUT/ul/sa" -i "$OUT/ul/classes2" --input-class-only "$DB"; files ul-sa "$OUT/ul/sa"	# standalone runs are not touched by the move
fi

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "INFO cores: $cores_before -> $cores_after"
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) sa $(sha256sum "$INST/lib/libcubridsa.so" | cut -c1-12)"
echo "INFO out: $OUT"
