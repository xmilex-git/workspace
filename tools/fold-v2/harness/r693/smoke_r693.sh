#!/bin/bash
# smoke_r693.sh <install> — map ticket #693: loaddb and unloaddb of a database on another host (db@host). Written
# by mksmoke.py from smoke_head.sh, the loaddb and unloaddb sections of ../u2/smoke/smoke_u2.sh and smoke_tail.sh.
# Every tool runs inside a network namespace whose address is not one of this host's, against <db>@HOSTIP (the
# veth's host end): the namespace shares this host's file system, so the files a command line names are the same
# on both sides, and the OBS lines tell whether they were read and written as on develop. Every run creates its
# own database (r693) under its output directory. The same script on a develop install is the baseline:
#   diff <(grep '^OBS' base.log) <(grep '^OBS' new.log)
# Rewrites the install's cubrid.conf (restored on exit). Needs sudo for the namespace.
# ONLY="ld ul x" runs some of the sections (the default is all; x: the cases this ticket adds).
set -u
INST="${1:?install}"; DB=r693
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/r693/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/r693.conf}
ONLY=" ${ONLY:-ld ul x} "
NS=ws693; HOSTIP=10.93.0.1; NSIP=10.93.0.2
T="$DB@$HOSTIP"; OP=$DB; LP=$DB
mkdir -p "$OUT/cwd" "$OUT/db/$DB"
# (an install unpacked from a CI archive finds its libraries by LD_LIBRARY_PATH)
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
cleanup() {
  pkill -P $$ > /dev/null 2>&1
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1
  cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"
  /usr/bin/sudo /usr/sbin/ip netns del $NS > /dev/null 2>&1
  /usr/bin/sudo /usr/sbin/ip link del ${NS}h > /dev/null 2>&1
}
trap cleanup EXIT
/usr/bin/sudo /usr/sbin/ip netns add $NS || { echo "ABORT: netns"; exit 2; }
/usr/bin/sudo /usr/sbin/ip link add ${NS}h type veth peer name ${NS}n
/usr/bin/sudo /usr/sbin/ip link set ${NS}n netns $NS
/usr/bin/sudo /usr/sbin/ip addr add $HOSTIP/24 dev ${NS}h
/usr/bin/sudo /usr/sbin/ip link set ${NS}h up
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip addr add $NSIP/24 dev ${NS}n
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip link set ${NS}n up
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip link set lo up
# far <command...>: the command inside the namespace, as this user, in this directory, with this umask
cat > "$OUT/ns.sh" <<EOF
#!/bin/bash
umask "\$1"; cd "\$2" || exit 97; shift 2
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:\$PATH" LD_LIBRARY_PATH="$INST/lib:\${LD_LIBRARY_PATH:-}"
exec "\$@"
EOF
chmod +x "$OUT/ns.sh"
far() { /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" "$OUT/ns.sh" "$(umask)" "$PWD" "$@"; }
# toolpid: the tool a far in the background started: the cub_admin inside the namespace (other sessions and
# containers of this user run tools too, and sudo does not hand a kill -9 on)
toolpid() { local i p; for i in $(seq 1 100); do for p in $(/usr/bin/sudo /usr/sbin/ip netns pids $NS 2> /dev/null); do [ "$(cat /proc/$p/comm 2> /dev/null)" = cub_admin ] && { echo "$p"; return; }; done; sleep 0.05; done; echo 0; }
cp "$SESSCONF" "$OUT/session.conf"
(cd $WS && CONF=$OUT/session.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }
echo "INFO namespace peer $NSIP -> $HOSTIP, port $(sed -n 's/^cubrid_port_id=//p' "$OUT/session.conf")"

norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/0x[0-9a-fA-F]+/ADDR/g' -e 's/(Mon|Tue|Wed|Thu|Fri|Sat|Sun) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +[0-9]+ [0-9:]+ [0-9]+/TIMESTAMP/g' -e 's/[0-9]+(\.[0-9]+)?/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g' -e 's/#{3,}/###/g'; }
emit() { # <case> <stream> <file>
  norm < "$3" | /usr/bin/grep -v '^ *$' | sed "s/^/OBS $1 $2: /"
}
# run <case> <command...>: stdin is /dev/null unless STDIN names a file
run() {
  local c=$1; shift
  (cd "$OUT/cwd" && far timeout ${TMO:-90} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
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
# who is still connected: asked on this host
tran() { (cd "$OUT/cwd" && timeout 90 cubrid tranlist -s "$DB" < /dev/null > "$OUT/$1.out" 2> "$OUT/$1.err"; echo $? > "$OUT/$1.rc")
  emit "$1" out "$OUT/$1.out"; emit "$1" err "$OUT/$1.err"; echo "OBS $1 rc: $(cat "$OUT/$1.rc")"; }
maps() { echo "INFO maps $1: libcubridcs=$(/usr/bin/grep -c 'libcubridcs' /proc/$2/maps 2>/dev/null) libcubridsa=$(/usr/bin/grep -c 'libcubridsa' /proc/$2/maps 2>/dev/null)"; }
# hold <seconds> <sql>: a transaction that keeps its locks for a while (background)
hold() { { printf '%s;\n' "$2"; sleep "$1"; } | csql -u dba ${PW:+-p $PW} --no-auto-commit "$DB" > "$OUT/hold.out" 2>&1 & }

sql "CREATE TABLE t1 (a INT PRIMARY KEY, b VARCHAR(10)); CREATE INDEX i1 ON t1 (b); CREATE TABLE t2 (a INT)"
sql "INSERT INTO t1 VALUES (1, 'a'), (2, 'b'), (3, 'c')"
sql "INSERT INTO t2 SELECT ROWNUM FROM db_class a, db_class b LIMIT 3000"
sql "CREATE USER u1; CREATE TABLE u1.t3 (a INT); INSERT INTO u1.t3 VALUES (1)"
sql "CREATE VIEW v1 AS SELECT * FROM t1"
echo "INFO setup errors: $(/usr/bin/grep -c -i 'error' "$OUT/sql.out")"


if [[ $ONLY == *" ld "* ]]; then
# ---- loaddb
L="$OUT/ld"; mkdir -p "$L"
ldlog() { LP=$(ls "$OUT/cwd" | sed -n 's/_loaddb\.log$//p' | head -1); LP=${LP:-$DB}; echo "OBS $1 log name: $LP" | norm; file "$1-log" "$OUT/cwd/${LP}_loaddb.log"; rm -f "$OUT/cwd/${LP}_loaddb.log"; }	# the log file of the run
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
ld ld1 -u dba -s "$L/sch" -i "$L/idx" -d "$L/obj" --trigger-file "$L/trg" "$T"; errlog loaddb ld1
q ld1 "SELECT COUNT(*), SUM(a) FROM lt1 UNION ALL SELECT COUNT(*), SUM(a) FROM lt2"
q ld1 "SELECT class_name, index_name FROM db_index WHERE class_name LIKE 'lt%' ORDER BY 1, 2"
q ld1 "SELECT COUNT(*) FROM db_trigger; SELECT current_val FROM db_serial WHERE name = 'ls1'"
sql "DELETE FROM lt1; DELETE FROM lt2 WHERE a < 0"; sql "DROP TRIGGER ltr1"
ld ld2 -u dba -v -c 1000 -d "$L/obj" "$T"
q ld2 "SELECT COUNT(*), SUM(a) FROM lt1 UNION ALL SELECT COUNT(*), SUM(a) FROM lt2"
ld ld3 -d "$L/obj" "$T"			# no user: PUBLIC
ld ld4 -u u1 -d "$L/obj" "$T"			# a user without the right to insert
printf "%%class [t3] ([a])\n7\n8\n" > "$L/obj-u1"
ld ld5 -u u1 -d "$L/obj-u1" "$T"; q ld5 "SELECT COUNT(*), SUM(a) FROM u1.t3"
printf "11 'p'\n12 'q'\n" > "$L/obj-table"
ld ld6 -u dba --table lt3 -d "$L/obj-table" "$T"; q ld6 "SELECT COUNT(*), SUM(a) FROM lt3"
ld ld7 -u dba --table nosuch -d "$L/obj-table" "$T"
ld ld8 -u dba "$T" "$L/obj-table"		# the object file as an argument: no class line
printf "%%class [lt3] ([a] [b])\n21 'r'\n" > "$L/obj-arg"
ld ld9 -u dba "$T" "$L/obj-arg"; q ld9 "SELECT COUNT(*), SUM(a) FROM lt3"
# errors in the object file: a line that does not parse, a key twice, an unknown class and attribute
printf "%%class [lt3] ([a] [b])\n31 's'\n32 's' extra 'x\n33 't'\n" > "$L/obj-syntax"
ld ld10 -u dba -d "$L/obj-syntax" "$T"; q ld10 "SELECT COUNT(*), SUM(a) FROM lt3"
printf "%%class [lt1] ([a] [b])\n5001 'k'\n5001 'k'\n5002 'k'\n" > "$L/obj-dup"
ld ld11 -u dba -d "$L/obj-dup" "$T"; q ld11 "SELECT COUNT(*) FROM lt1 WHERE a > 5000"
printf -- "-670\n" > "$L/errctl"
ld ld12 -u dba -e "$L/errctl" -d "$L/obj-dup" "$T"; q ld12 "SELECT COUNT(*) FROM lt1 WHERE a > 5000"
ld ld13 -u dba -e "$L/nofile" -d "$L/obj-dup" "$T"
printf "%%class [nosuch] ([a])\n1\n" > "$L/obj-noclass"; printf "%%class [lt3] ([a] [zz])\n1 2\n" > "$L/obj-noattr"
ld ld14 -u dba -d "$L/obj-noclass" "$T"
ld ld15 -u dba -d "$L/obj-noattr" "$T"
ld ld16 -u dba --data-file-check-only -d "$L/obj-syntax" "$T"
ld ld17 -u dba --data-file-check-only -d "$L/obj" "$T"
ld ld18 -u dba --load-only -d "$L/obj-arg" "$T"
ld ld19 -u dba --load-only --data-file-check-only -d "$L/obj-arg" "$T"
ld ld20 -u dba --data-file-check-only -e "$L/errctl" -d "$L/obj-arg" "$T"
# files that are not there
ld ld21 -u dba -d "$L/nofile" "$T"
ld ld22 -u dba -s "$L/nofile" -d "$L/obj-arg" "$T"
ld ld23 -u dba -i "$L/nofile" -d "$L/obj-arg" "$T"
ld ld24 -u dba --trigger-file "$L/nofile" -d "$L/obj-arg" "$T"
ld ld25 -u dba --ignore-class-file "$L/nofile" -d "$L/obj-arg" "$T"
ld ld26 -u dba --schema-file-list "$L/nofile" "$T"
# the classes to skip; a list of schema files, the files beside it
printf 'lt2\n' > "$L/ignore"; sql "DELETE FROM lt1"
ld ld27 -u dba -v --ignore-class-file "$L/ignore" -d "$L/obj" "$T"
q ld27 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
printf 'CREATE TABLE lt4 (a INT);\n' > "$L/sch-a"; printf 'CREATE TABLE lt5 (a INT);\nCREATE VIEW lv5 AS SELECT * FROM lt5;\n' > "$L/sch-b"
printf 'sch-a\n\nsch-b\n' > "$L/schlist"; printf 'sch-a\nsch-none\n' > "$L/schlist-bad"; : > "$L/schlist-empty"
ld ld28 -u dba -v --schema-file-list "$L/schlist" "$T"; q ld28 "SELECT class_name FROM db_class WHERE class_name IN ('lt4', 'lt5', 'lv5') ORDER BY 1"
ld ld29 -u dba --schema-file-list "$L/schlist-bad" "$T"
ld ld30 -u dba --schema-file-list "$L/schlist-empty" "$T"
ld ld31 -u dba --schema-file-list "$L/schlist" -s "$L/sch" "$T"
# a schema file that fails at a line, and the restart from that line
printf 'CREATE TABLE lt6 (a INT);\nCREATE TABLE lt6 (a INT);\nCREATE TABLE lt7 (a INT);\n' > "$L/sch-err"
ld ld32 -u dba -v -s "$L/sch-err" "$T"
ld ld33 -u dba -v -s "$L/sch-err:3" "$T"; q ld33 "SELECT class_name FROM db_class WHERE class_name IN ('lt6', 'lt7') ORDER BY 1"
ld ld34 -u dba -s "$L/sch-err:9" "$T"
printf 'CREATE INDEX li3 ON lt3 (a);\nCREATE INDEX li3 ON lt3 (a);\n' > "$L/idx-err"
ld ld35 -u dba -v -i "$L/idx-err" "$T"
printf 'CREATE TRIGGER ltr2 BEFORE INSERT ON nosuch EXECUTE REJECT;\n' > "$L/trg-err"
ld ld36 -u dba -i "$L/idx" --trigger-file "$L/trg-err" "$T"
# the options of a load
sql "DELETE FROM lt1; DELETE FROM lt2"
ld ld37 -u dba --no-statistics --no-oid --estimated-size 1000 -c 500 -d "$L/obj" "$T"; q ld37 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
sql "DELETE FROM lt1; DELETE FROM lt2"
ld ld38 -u dba --no-logging -d "$L/obj" "$T"; q ld38 "SELECT COUNT(*) FROM lt1 UNION ALL SELECT COUNT(*) FROM lt2"
sql "DROP INDEX li1 ON lt1; DROP INDEX li2 ON lt2"
ld ld39 -u dba -v --no-logging-index -i "$L/idx" "$T"; q ld39 "SELECT COUNT(*) FROM lt1 WHERE b > 'v2'"
printf 'CREATE TABLE lt8 (a INT, b INT);\n' > "$L/sch-cmp"
ld ld40 -u dba --compare-storage-order -s "$L/sch-cmp" "$T"
printf 'CREATE TABLE lt9 (a INT);\n' > "$L/sch-nous"; printf "%%class [lt9] ([a])\n1\n" > "$L/obj-nous"
ld ld41 -u dba --no-user-specified-name -v -s "$L/sch-nous" -d "$L/obj-nous" "$T"; q ld41 "SELECT COUNT(*) FROM lt9"
ld ld42 -u dba -c 0 -d "$L/obj-arg" "$T"
ld ld43 -u dba -c x -d "$L/obj-arg" "$T"
run ld44 cubrid loaddb -C; run ld45 cubrid loaddb -C -u dba "$T"; ld ld46 -u dba -d "$L/obj-arg" "$T" "$L/obj-table"
ld ld47 -u nosuch -d "$L/obj-arg" "$T"
# a long line, and a file without a last new line
{ echo '%class [lt2] ([a] [c] [d])'; printf "9001 date '2020-01-02' '%s'\n" "$(head -c 3500 /dev/zero | tr '\0' 'z')"; printf "9002 date '2020-01-02' 'e'"; } > "$L/obj-long"
ld ld48 -u dba -d "$L/obj-long" "$T"; q ld48 "SELECT a, LENGTH(d) FROM lt2 WHERE a > 9000 ORDER BY a"
# relative paths are the directory's the tool runs in, and the messages name the files as they were typed
sql "DELETE FROM lt3"
(cd "$L" && far timeout 90 cubrid loaddb -C -u dba -v -s sch-err:3 -i idx-err -d obj-arg --ignore-class-file ignore -e errctl "$T" > "$OUT/ld53.out" 2> "$OUT/ld53.err" < /dev/null; echo $? > "$OUT/ld53.rc")
emit ld53 out "$OUT/ld53.out"; emit ld53 err "$OUT/ld53.err"; echo "OBS ld53 rc: $(cat "$OUT/ld53.rc")"; file ld53-log "$L/${LP}_loaddb.log"; rm -f "$L/${LP}_loaddb.log"
(cd "$L" && far timeout 90 cubrid loaddb -C -u dba --schema-file-list schlist-bad "$T" > "$OUT/ld54.out" 2> "$OUT/ld54.err" < /dev/null; echo $? > "$OUT/ld54.rc")
emit ld54 out "$OUT/ld54.out"; emit ld54 err "$OUT/ld54.err"; echo "OBS ld54 rc: $(cat "$OUT/ld54.rc")"; rm -f "$L/${LP}_loaddb.log"
q ld53 "SELECT COUNT(*), SUM(a) FROM lt3"
# two loads at once
{ echo '%class [lt4] ([a])'; seq 1 20000; } > "$L/obj-big4"; { echo '%class [lt5] ([a])'; seq 1 20000; } > "$L/obj-big5"
(cd "$OUT/cwd" && mkdir -p two && cd two && far cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-big4" "$T" > "$OUT/ld49a.out" 2> "$OUT/ld49a.err" < /dev/null; echo $? > "$OUT/ld49a.rc") &
run ld49 cubrid loaddb -C -u dba -c 1000 -d "$L/obj-big5" "$T"; rm -f "$OUT/cwd/${LP}_loaddb.log"
wait; emit ld49a out "$OUT/ld49a.out"; emit ld49a err "$OUT/ld49a.err"; echo "OBS ld49a rc: $(cat "$OUT/ld49a.rc")"
q ld49 "SELECT COUNT(*), SUM(a) FROM lt4 UNION ALL SELECT COUNT(*), SUM(a) FROM lt5"
# a password
sql "ALTER USER dba PASSWORD 'r693pw'"; PW=r693pw
ld ld-pw-none -u dba -d "$L/obj-arg" "$T"
ld ld-pw-good -u dba -p r693pw -d "$L/obj-arg" "$T"
ld ld-pw-bad -u dba -p wrong -d "$L/obj-arg" "$T"
sql "ALTER USER dba PASSWORD ''"; PW=
ld ld-err1 -u dba -d "$L/obj-arg" "nodb_r693@$HOSTIP"
# the tool is interrupted, then killed, in the middle of a load: what was committed stays, the session ends
{ echo '%class [lt8] ([a] [b])'; seq 1 3000000 | awk '{ print $1, $1 }'; } > "$L/obj-huge"
(cd "$OUT/cwd" && far timeout --preserve-status -s INT 2 cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-huge" "$T" < /dev/null > "$OUT/ld50.out" 2> "$OUT/ld50.err"; echo $? > "$OUT/ld50.rc")
emit ld50 out "$OUT/ld50.out"; emit ld50 err "$OUT/ld50.err"; echo "OBS ld50 rc: $(cat "$OUT/ld50.rc")"
sleep 3; tran ld50-after
echo "OBS ld50 rows: $(csql -u dba -l -c "SELECT CASE WHEN COUNT(*) BETWEEN 1 AND 2999999 THEN 'some' ELSE 'all or none' END FROM lt8" "$DB" 2>&1 | /usr/bin/grep -c some)"
(cd "$OUT/cwd" && far cub_admin loaddb -C -u dba -c 1000 -d "$L/obj-huge" "$T" > "$OUT/ld51.out" 2>&1 < /dev/null) & MP=$!; sleep 2
maps loaddb $(toolpid)
kill -9 $(toolpid); wait $MP 2>/dev/null; sleep 5; tran ld51-after
rm -f "$OUT/cwd/${LP}_loaddb.log"
ld ld52 -u dba -d "$L/obj-arg" "$T"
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
ul ul1 "$T"; errlog unloaddb ul1
OP=$(ls "$U/ul1" | sed -n 's/_schema$//p'); OP=${OP:-$DB}
ul ul2 -s "$T"
ul ul3 -d "$T"
ul ul4 -v "$T"
printf 'dba.ut1\ndba.ut3\n' > "$U/classes"; printf 'dba.ut2\n' > "$U/classes2"; printf 'dba.nosuch\n' > "$U/classes-bad"; : > "$U/classes-empty"
ul ul5 -i "$U/classes" "$T"
ul ul6 -i "$U/classes" --input-class-only "$T"
ul ul7 -i "$U/classes2" --include-reference "$T"
ul ul8 -i "$U/classes2" --input-class-only --include-reference "$T"
ul ul9 -i "$U/classes-bad" "$T"
ul ul10 -i "$U/classes-empty" "$T"
ul ul11 -i "$U/nofile" "$T"
ul ul12 --datafile-per-class "$T"
ul ul13 --output-prefix pfx "$T"
ul ul14 --split-schema-files "$T"
ul ul15 -u u1 "$T"
ul ul16 -u u1 --as-dba "$T"
ul ul17 --as-dba "$T"
ul ul18 --keep-storage-order -s "$T"
ul ul19 --latest-image -d "$T"
ul ul20 --estimated-size 100 --cached-pages 10 -d "$T"
ul ul21 --cached-pages 0 -d "$T"
ul ul22 --hash-file "$U/hashfile" -d "$T"; echo "OBS ul22 hashfile: $([ -e "$U/hashfile" ] && echo left || echo none)"
ul ul23 --use-string-buffer -1 "$T"
ul ul24 --use-string-buffer 4000 --use-request-pages 10 -d "$T"
ul ul25 --use-request-pages 2000 "$T"
BINARY=1 ul ul26 --data-format 1 -d "$T"
BINARY=2 ul ul27 --data-format 2 -d "$T"
ul ul28 --data-format 9 "$T"
ul ul29 --sampling-test 10 -d "$T"
ul ul30 -v --enhanced-estimates -d "$T"
ul ul31 --thread-count 200 "$T"
mkdir -p "$U/ul32"; run ul32 cubrid unloaddb -C -O "$U/ul32" --thread-count 4 -d "$T"	# the rows of a class in any order
files ul32 "$U/ul32"; for f in $(ls "$U/ul32" | sort); do echo "OBS ul32 sorted $f: $(ulmask < "$U/ul32/$f" | LC_ALL=C sort | md5sum | cut -c1-12) bytes $(ulmask < "$U/ul32/$f" | wc -c)"; done
# two processes that share the pages of the classes
mkdir -p "$U/ul33a" "$U/ul33b"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/ul33a" --process 1/2 -d "$T" > "$OUT/ul33a.out" 2> "$OUT/ul33a.err" < /dev/null; echo $? > "$OUT/ul33a.rc") &
run ul33b cubrid unloaddb -C -O "$U/ul33b" --process 2/2 -d "$T"
wait; emit ul33a out "$OUT/ul33a.out"; emit ul33a err "$OUT/ul33a.err"; echo "OBS ul33a rc: $(cat "$OUT/ul33a.rc")"
files ul33a "$U/ul33a"; files ul33b "$U/ul33b"
echo "OBS ul33 rows: $(cat "$U/ul33a"/*_objects "$U/ul33b"/*_objects 2>/dev/null | LC_ALL=C sort | md5sum | cut -c1-12) lines $(cat "$U/ul33a"/*_objects "$U/ul33b"/*_objects 2>/dev/null | wc -l)"
ul ul34 --process 3/2 "$T"
ul ul35 --process x "$T"
run ul36 cubrid unloaddb -C -O "$U/nodir" "$T"
(cd "$OUT/cwd" && mkdir -p rel && cd rel && far timeout 90 cub_admin unloaddb -C "$T" > "$OUT/ul37.out" 2> "$OUT/ul37.err" < /dev/null; echo $? > "$OUT/ul37.rc")	# no output path: the directory it runs in
emit ul37 out "$OUT/ul37.out"; emit ul37 err "$OUT/ul37.err"; echo "OBS ul37 rc: $(cat "$OUT/ul37.rc")"; uldir ul37 "$OUT/cwd/rel"
run ul38 cubrid unloaddb -C; run ul39 cubrid unloaddb -C "$T" extra
mkdir -p "$U/ro" && chmod 555 "$U/ro"; run ul40 cubrid unloaddb -C -O "$U/ro" "$T"; chmod 755 "$U/ro"; files ul40 "$U/ro"
# relative paths are the directory's the tool runs in; a new file takes the mode the tool's umask allows
mkdir -p "$U/rel/out" "$U/um"; cp "$U/classes2" "$U/rel/cls"
(cd "$U/rel" && far timeout 90 cubrid unloaddb -C -O out -i cls --input-class-only --hash-file hf "$T" > "$OUT/ul41.out" 2> "$OUT/ul41.err" < /dev/null; echo $? > "$OUT/ul41.rc")
emit ul41 out "$OUT/ul41.out"; emit ul41 err "$OUT/ul41.err"; echo "OBS ul41 rc: $(cat "$OUT/ul41.rc")"; uldir ul41 "$U/rel/out"; files ul41-dir "$U/rel"
(cd "$U/rel" && far timeout 90 cubrid unloaddb -C -O nodir -i nocls "$T" > "$OUT/ul42.out" 2> "$OUT/ul42.err" < /dev/null; echo $? > "$OUT/ul42.rc")
emit ul42 out "$OUT/ul42.out"; emit ul42 err "$OUT/ul42.err"; echo "OBS ul42 rc: $(cat "$OUT/ul42.rc")"
(umask 027; cd "$OUT/cwd" && far timeout 90 cubrid unloaddb -C -O "$U/um" --datafile-per-class --split-schema-files "$T" > "$OUT/ul43.out" 2> "$OUT/ul43.err" < /dev/null; echo $? > "$OUT/ul43.rc")
emit ul43 out "$OUT/ul43.out"; emit ul43 err "$OUT/ul43.err"; echo "OBS ul43 rc: $(cat "$OUT/ul43.rc")"; echo "OBS ul43 modes: $(stat -c '%a' "$U/um"/* | sort | uniq -c | tr '\n' ' ')"
(umask 027; cd "$OUT/cwd" && far timeout 90 cubrid unloaddb -C -O "$U/um" "$T" > /dev/null 2>&1); echo "OBS ul44 modes of files that were there: $(stat -c '%a' "$U/um"/* | sort | uniq -c | tr '\n' ' ')"
# (a binary file's rows are not lines: ul26 and ul27 are compared by size here and by what they load below)
# what was unloaded loads again: text, binary and compressed
for fmt in 0 1 2; do
  mkdir -p "$U/rt$fmt"; run ul-rt$fmt-unload cubrid unloaddb -C -O "$U/rt$fmt" --data-format $fmt -i "$U/classes" --input-class-only "$T"
  sql "DELETE FROM ut3; DELETE FROM ut2; DELETE FROM ut1"
  run ul-rt$fmt-load cubrid loaddb -C -u dba -d "$U/rt$fmt/${OP}_objects" "$T"; rm -f "$OUT/cwd/${LP}_loaddb.log"
  q ul-rt$fmt "SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut3 UNION ALL SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut1"
  q ul-rt$fmt "SELECT a, b, c, d, e, f, g, h, j, k, l FROM ut1 ORDER BY a"
done
sql "INSERT INTO ut2 VALUES (1, 'one'), (2, NULL), (3, 'three')"
sql "ALTER USER dba PASSWORD 'r693pw'"; PW=r693pw
ul ul-pw-none -s "$T"
ul ul-pw-good -s -p r693pw "$T"
ul ul-pw-bad -s -p wrong "$T"
ul ul-pw-user -s -u u1 "$T"
sql "ALTER USER dba PASSWORD ''"; PW=
ul ul-err1 "nodb_r693@$HOSTIP"
ul ul-user-bad -u nosuch "$T"
# the tool is interrupted, then killed, in the middle of an unload: the session ends, no scratch file is left
sql "CREATE TABLE ut5 (a INT, b VARCHAR(200))"
for i in 1 2 3 4; do sql "INSERT INTO ut5 SELECT ROWNUM, 'row' || ROWNUM || REPEAT('x', 150) FROM db_class a, db_class b, db_class c LIMIT 200000"; done
tmp_before=$(ls /tmp "$INST/tmp" 2>/dev/null | /usr/bin/grep -c fhash_)
mkdir -p "$U/int1" "$U/int2"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/int1" -d "$T" < /dev/null > "$OUT/ul50.out" 2> "$OUT/ul50.err") & MP=$!
midway "$U/int1/${OP}_objects"; kill -INT $(toolpid); wait $MP; echo $? > "$OUT/ul50.rc"
emit ul50 out "$OUT/ul50.out"; emit ul50 err "$OUT/ul50.err"; echo "OBS ul50 rc: $(cat "$OUT/ul50.rc")"; files ul50 "$U/int1"
echo "OBS ul50 objects file: $([ "$(stat -c %s "$U/int1/${OP}_objects")" -lt 142388773 ] && echo partial || echo whole)"
sleep 3; tran ul50-after
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/int2" -d "$T" > "$OUT/ul51.out" 2>&1 < /dev/null) & MP=$!
midway "$U/int2/${OP}_objects"; maps unloaddb $(toolpid)
kill -9 $(toolpid); wait $MP 2>/dev/null; sleep 5; tran ul51-after
echo "OBS ul51 objects file: $([ "$(stat -c %s "$U/int2/${OP}_objects")" -lt 142388773 ] && echo partial || echo whole)"
echo "OBS ul51 scratch files: $(( $(ls /tmp "$INST/tmp" 2>/dev/null | /usr/bin/grep -c fhash_) - tmp_before ))"
ul ul52 -i "$U/classes2" --input-class-only "$T"
# extractor threads (--thread-count): the rows of a class come in any order, so the sorted lines are compared
ult() { local c=$1; shift; mkdir -p "$U/$c"; run "$c" cubrid unloaddb -C -O "$U/$c" "$@"; uldir "$c" "$U/$c"; }
# left: the extractor and writer threads the server still has (it names them; before the move they were the tool's)
left() { cat /proc/$(ps -u "$USER" -o pid=,args= | awk -v d="$DB" '$2 ~ /cub_server$/ && $3 == d { print $1 }')/task/*/comm 2>/dev/null | /usr/bin/grep -c '^unload_'; }
sthreads() { echo 0; }
ult ul60 --thread-count 4 -d "$T"
th1=$(sthreads)
ult ul61 --thread-count 4 -d "$T"
echo "OBS ul61 server threads left by a run: $(left)"
ult ul62 --thread-count 2 --datafile-per-class "$T"
# compressed blocks are cut where the threads' timing puts them: the file is compared by what it loads
mkdir -p "$U/ul63"; run ul63 cubrid unloaddb -C -O "$U/ul63" --thread-count 3 --data-format 2 -i "$U/classes" --input-class-only -d "$T"; files ul63 "$U/ul63"
sql "DELETE FROM ut3; DELETE FROM ut2; DELETE FROM ut1"
run ul63-load cubrid loaddb -C -u dba -d "$U/ul63/${OP}_objects" "$T"; rm -f "$OUT/cwd/${LP}_loaddb.log"
q ul63 "SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut3 UNION ALL SELECT COUNT(*), SUM(a), SUM(LENGTH(b)) FROM ut1"
q ul63 "SELECT a, b, c, d, e, f, g, h, j, k, l FROM ut1 ORDER BY a"
sql "INSERT INTO ut2 VALUES (1, 'one'), (2, NULL), (3, 'three')"
ult ul64 --thread-count 8 -i "$U/classes" --input-class-only -d "$T"
ult ul65 --thread-count 1 --use-request-pages 3 --use-string-buffer 100 -d "$T"
mkdir -p "$U/ul66"; (cd "$OUT/cwd" && far timeout 120 cub_admin unloaddb -C -O "$U/ul66" --thread-count 4 -v -d "$T" > "$OUT/ul66.out" 2> "$OUT/ul66.err" < /dev/null; echo $? > "$OUT/ul66.rc")
emit ul66 err "$OUT/ul66.err"; echo "OBS ul66 rc: $(cat "$OUT/ul66.rc") gauge lines: $([ "$(/usr/bin/grep -c '%' "$OUT/ul66.out")" -gt 3 ] && echo some || echo none)"; uldir ul66 "$U/ul66"
mkdir -p "$U/ul67"; run ul67 cubrid unloaddb -C -O "$U/ul67" --thread-count 4 --sampling-test 100 -d "$T"; files ul67 "$U/ul67"
# two processes, each with extractor threads
mkdir -p "$U/ul68a" "$U/ul68b"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/ul68a" --process 1/2 --thread-count 3 -d "$T" > "$OUT/ul68a.out" 2> "$OUT/ul68a.err" < /dev/null; echo $? > "$OUT/ul68a.rc") &
run ul68b cubrid unloaddb -C -O "$U/ul68b" --process 2/2 --thread-count 3 -d "$T"
wait; emit ul68a out "$OUT/ul68a.out"; emit ul68a err "$OUT/ul68a.err"; echo "OBS ul68a rc: $(cat "$OUT/ul68a.rc")"
echo "OBS ul68 rows: $(cat "$U/ul68a"/*_objects "$U/ul68b"/*_objects 2>/dev/null | LC_ALL=C sort | md5sum | cut -c1-12) lines $(cat "$U/ul68a"/*_objects "$U/ul68b"/*_objects 2>/dev/null | wc -l)"
# the tool is killed in the middle of an unload with extractor threads: the session and its threads end
th1=$(sthreads); mkdir -p "$U/int3" "$U/int4"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/int3" --thread-count 4 -d "$T" > "$OUT/ul69.out" 2>&1 < /dev/null) & MP=$!
midway "$U/int3/${OP}_objects"; kill -9 $(toolpid); wait $MP 2>/dev/null; sleep 5; tran ul69-after
echo "OBS ul69 objects file: $([ "$(stat -c %s "$U/int3/${OP}_objects")" -lt 142388773 ] && echo partial || echo whole) server threads left: $(left)"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$U/int4" --thread-count 4 -d "$T" < /dev/null > "$OUT/ul70.out" 2> "$OUT/ul70.err") & MP=$!
midway "$U/int4/${OP}_objects"; kill -INT $(toolpid); wait $MP; echo $? > "$OUT/ul70.rc"; sleep 3; tran ul70-after
emit ul70 out "$OUT/ul70.out"; emit ul70 err "$OUT/ul70.err"; echo "OBS ul70 rc: $(cat "$OUT/ul70.rc") server threads left: $(left)"
# an object file that cannot be written while the threads run
mkdir -p "$U/full"; ln -s /dev/full "$U/full/${OP}_objects"
run ul71 cubrid unloaddb -C -O "$U/full" --thread-count 4 -d "$T"; echo "OBS ul71 server threads left: $(left)"
ult ul72 --thread-count 4 -i "$U/classes2" --input-class-only "$T"
fi

if [[ $ONLY == *" x "* ]]; then
# ---- the cases of this ticket
X="$OUT/x"; mkdir -p "$X"
# tranidx <utility>: the transaction index of the utility's session
tranidx() { cubrid tranlist -s "$DB" 2> /dev/null | awk -v u="$1" '$0 ~ u { sub(/\(.*/, "", $1); print $1; exit }'; }
# contall <pid>: continue a far and what it started (the sudo above a stopped tool stops itself)
contall() { local c; for c in $(pgrep -P "$1"); do contall "$c"; done; /usr/bin/sudo kill -CONT "$1" 2> /dev/null; }
# a tool that is stopped while its unload waits for it, and killtran: the server's transaction ends
[[ $ONLY == *" ul "* ]] || { sql "CREATE TABLE ut5 (a INT, b VARCHAR(200))"
  for i in 1 2 3 4; do sql "INSERT INTO ut5 SELECT ROWNUM, 'row' || ROWNUM || REPEAT('x', 150) FROM db_class a, db_class b, db_class c LIMIT 200000"; done; }
mkdir -p "$X/stop"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$X/stop" -d "$T" < /dev/null > "$OUT/x1.out" 2> "$OUT/x1.err") & MP=$!
midway "$X/stop/${OP}_objects"; TP=$(toolpid); kill -STOP $TP; sleep 2
size1=$(stat -c %s "$X/stop/${OP}_objects"); sleep 2; size2=$(stat -c %s "$X/stop/${OP}_objects")
echo "OBS x1 objects file while the tool is stopped: $([ "$size1" = "$size2" ] && echo still || echo grows)"
idx=$(tranidx unloaddb); echo "OBS x1 tranlist has the unload: $([ -n "$idx" ] && echo yes || echo no)"
(cd "$OUT/cwd" && timeout 30 cubrid killtran -i "${idx:-9999}" -f "$DB" < /dev/null > "$OUT/x1k.out" 2> "$OUT/x1k.err"; echo $? > "$OUT/x1k.rc")
emit x1k out "$OUT/x1k.out"; emit x1k err "$OUT/x1k.err"; echo "OBS x1k rc: $(cat "$OUT/x1k.rc")"
sleep 5; tran x1-stopped
kill -CONT $TP; contall $MP; wait $MP; echo $? > "$OUT/x1.rc"
emit x1 out "$OUT/x1.out"; emit x1 err "$OUT/x1.err"; echo "OBS x1 rc: $(cat "$OUT/x1.rc")"
echo "OBS x1 objects file: $([ "$(stat -c %s "$X/stop/${OP}_objects")" -lt 142388773 ] && echo partial || echo whole)"
sleep 2; tran x1-after
# the same for a load
[ -f "$OUT/ld/obj-huge" ] || { mkdir -p "$OUT/ld"; sql "CREATE TABLE lt8 (a INT, b INT)"; { echo '%class [lt8] ([a] [b])'; seq 1 3000000 | awk '{ print $1, $1 }'; } > "$OUT/ld/obj-huge"; }
(cd "$OUT/cwd" && far cub_admin loaddb -C -u dba -c 1000 -d "$OUT/ld/obj-huge" "$T" < /dev/null > "$OUT/x2.out" 2> "$OUT/x2.err") & MP=$!
sleep 3; TP=$(toolpid); kill -STOP $TP; sleep 2
idx=$(tranidx loaddb); echo "OBS x2 tranlist has the load: $([ -n "$idx" ] && echo yes || echo no)"
(cd "$OUT/cwd" && timeout 30 cubrid killtran -i "${idx:-9999}" -f "$DB" < /dev/null > "$OUT/x2k.out" 2> "$OUT/x2k.err"; echo $? > "$OUT/x2k.rc")
emit x2k out "$OUT/x2k.out"; emit x2k err "$OUT/x2k.err"; echo "OBS x2k rc: $(cat "$OUT/x2k.rc")"
sleep 5; tran x2-stopped
kill -CONT $TP; contall $MP; wait $MP; echo $? > "$OUT/x2.rc"
emit x2 out "$OUT/x2.out"; emit x2 err "$OUT/x2.err"; echo "OBS x2 rc: $(cat "$OUT/x2.rc")"
rm -f "$OUT/cwd/${LP}_loaddb.log"; sleep 2; tran x2-after
sql "TRUNCATE TABLE lt8"
# a hash file whose path cannot be created; an output directory that is a file
mkdir -p "$X/h"; run x3 cubrid unloaddb -C -O "$X/h" --hash-file "$X/nodir/hf" -d "$T"; files x3 "$X/h"
: > "$X/notdir"; run x4 cubrid unloaddb -C -O "$X/notdir" "$T"
# a file the tool cannot read
printf "%%class [lt3] ([a] [b])\n41 'u'\n" > "$X/obj-noread"; chmod 000 "$X/obj-noread"
run x5 cubrid loaddb -C -u dba -d "$X/obj-noread" "$T"; rm -f "$OUT/cwd/${LP}_loaddb.log"; chmod 644 "$X/obj-noread"
# FOLD lines (a build whose server sends file operations): what a hand-made client gets that names paths of the
# server's host. (What the tool answers to an operation its command line does not ask for is asked by the
# instrumented build: tla/record.sh, run "probe".)
if nm "$INST/lib/libcubrid.so.11.5" 2> /dev/null | /usr/bin/grep -q ' csql_tool_file_op'; then
mkdir -p "$X/srv"
PORT=$(sed -n 's/^cubrid_port_id=//p' "$OUT/session.conf")
raw() { /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" /usr/bin/python3 -I "$WS/tools/fold-v2/harness/r693/raw_files.py" $HOSTIP "$PORT" "$DB" "$@"; }
raw unloaddb "$X/srv" rawul refuse 2>&1 | norm | sed 's/^/FOLD x7 unloaddb refused: /' | head -8
echo "FOLD x7 files in the directory the request named: $(ls "$X/srv" | wc -l)"
printf 'secret-of-the-server\n' > "$X/srv/secret"
raw loaddb "$X/srv/secret" refuse 2>&1 | norm | sed 's/^/FOLD x8 loaddb refused: /' | head -8
sql "CREATE TABLE r693x (a INT)"
raw loaddb "$X/srv/secret" lie 2>&1 | norm | sed 's/^/FOLD x9 loaddb answered: /' | head -12
q x9 "SELECT COUNT(*) FROM r693x" | sed 's/^OBS/FOLD/'
sleep 2; tran x9-after | sed 's/^OBS/FOLD/'
fi
# what a run left beside the server: scratch names, files in the database's directory
echo "OBS x scratch files: $(ls /tmp "$INST/tmp" 2>/dev/null | /usr/bin/grep -c fhash_)"
echo "OBS x files in the database's directory: $(ls "$OUT/db/$DB" | /usr/bin/grep -c -v -E "^$DB|^lob$|^java$")"
fi

"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "INFO cores: $cores_before -> $cores_after"
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) sa $(sha256sum "$INST/lib/libcubridsa.so" | cut -c1-12)"
echo "INFO out: $OUT"
