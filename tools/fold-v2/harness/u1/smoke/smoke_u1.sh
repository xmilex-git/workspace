#!/bin/bash
# smoke_u1.sh <install> — map ticket #667 (U1): the admin utilities that do work in the server and became thin
# command tools (backupdb addvoldb checkdb vacuumdb cleanfiledb tde flashback checksumdb). Every run creates its
# own database (u1667) under its output directory, so two runs start from the same state. Each case prints the
# utility's stdout, stderr, exit status and the files it made as OBS lines with numbers, addresses and times
# replaced; the same script on the install before the move (cas-fold-v2 a8d042d57f, kept as
# <mode>/CUBRID-cas-fold-v2-u1base) is the baseline:
#   diff <(grep '^OBS' base.log) <(grep '^OBS' new.log)
# INFO lines are facts that are expected to differ. Rewrites the install's cubrid.conf; restored on exit.
set -u
INST="${1:?install}"; DB=u1667
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=$WS/.git_ignored_dir/scratch/fold-v2/u1/smoke
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/u1667.conf}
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
# flashback needs the supplemental log; its prompt waits flashback_timeout seconds; on a terminal its summary
# stops for a key every flashback_win_size lines
{ cat "$SESSCONF"; echo 'supplemental_log=1'; echo 'flashback_timeout=4'; echo 'flashback_win_size=6'; } > "$OUT/session.conf"
(cd $WS && CONF=$OUT/session.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
cores_before=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }

norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/0x[0-9a-fA-F]+/ADDR/g' -e 's/(Mon|Tue|Wed|Thu|Fri|Sat|Sun) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +[0-9]+ [0-9:]+ [0-9]+/TIMESTAMP/g' -e 's/Key: [0-9a-f]{64}/Key: HEX/' -e 's/[0-9]+(\.[0-9]+)?/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g' -e 's/#{3,}/###/g'; }
emit() { # <case> <stream> <file>
  norm < "$3" | /usr/bin/grep -v '^ *$' | sed "s/^/OBS $1 $2: /"
}
# run <case> <command...>: stdin is /dev/null unless STDIN names a file
run() {
  local c=$1; shift
  (cd "$OUT/cwd" && timeout ${TMO:-90} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"
}
file() { [ -f "$2" ] && emit "$1" file "$2" || echo "OBS $1 file: (none)"; }	# an -o output file
files() { echo "OBS $1 files: $(ls "$2" 2>/dev/null | norm | tr '\n' ' ')"; }	# the names in a directory
sql() { csql -u dba ${PW:+-p $PW} -c "$1" "$DB" >> "$OUT/sql.out" 2>&1; }
vols() { files "$1" "$OUT/db/$DB"; }
errlog() { # the utility's own error log: is it there, is it empty
  local f="$INST/log/${DB}_$1.err"; echo "OBS $2 errlog: $([ -f "$f" ] && { [ -s "$f" ] && echo nonempty || echo empty; } || echo none)"
}

sql "CREATE TABLE t1 (a INT PRIMARY KEY, b VARCHAR(10)); CREATE INDEX i1 ON t1 (b); CREATE TABLE t2 (a INT)"
sql "INSERT INTO t1 VALUES (1, 'a'), (2, 'b')"
sql "UPDATE t1 SET b = 'c' WHERE a = 1"
sql "DELETE FROM t1 WHERE a = 2"
sql "INSERT INTO t2 SELECT ROWNUM FROM db_class a, db_class b LIMIT 2000"
sql "CREATE USER u1"
echo "INFO setup errors: $(/usr/bin/grep -c -i 'error' "$OUT/sql.out")"

# ---- checkdb
run chk1 cubrid checkdb "$DB"; errlog checkdb chk1
run chk2 cubrid checkdb -C "$DB" dba.t1 dba.nosuch
run chk3 cubrid checkdb -C "$DB" t1
run chk4 cubrid checkdb -C -I i1 "$DB" dba.t1
run chk5 cubrid checkdb -C -I nix "$DB" dba.t1
run chk6 cubrid checkdb -C -I i1 "$DB" dba.t1 dba.t2
printf 'dba.t1\ndba.t2\n' > "$OUT/tables.txt"
run chk7 cubrid checkdb -C -i "$OUT/tables.txt" "$DB"
run chk8 cubrid checkdb -C -i "$OUT/nofile.txt" "$DB"
run chk9 cubrid checkdb -C -r "$DB"
run chk10 cubrid checkdb -C --check-prev-link "$DB"
run chk11 cubrid checkdb -C --repair-prev-link "$DB"
run chk12 cubrid checkdb -C --check-file-tracker --check-heap --check-catalog --check-btree --check-class-name "$DB"
run chk13 cubrid checkdb -C --check-btree "$DB" dba.t1
run chk14 cubrid checkdb -C "$DB" db_class
run chk15 cubrid checkdb -C -r "$DB" dba.t1

# ---- vacuumdb
run vac1 cubrid vacuumdb -C "$DB"
run vac2 cubrid vacuumdb -C --dump "$DB"
run vac3 cubrid vacuumdb -C --dump -o "$OUT/vac3.file" "$DB"; file vac3 "$OUT/vac3.file"
run vac4 cubrid vacuumdb -C --dump -o "$OUT/nodir/x" "$DB"
run vac5 cubrid vacuumdb -C -o "$OUT/vac5.file" "$DB"; file vac5 "$OUT/vac5.file"

# ---- cleanfiledb
run cln1 cubrid cleanfiledb -C "$DB"
run cln2 cubrid cleanfiledb -C -l "$DB"
run cln3 cubrid cleanfiledb -C -c "$DB"
run cln4 cubrid cleanfiledb -C -l -c -o "$OUT/cln4.file" "$DB"; file cln4 "$OUT/cln4.file"
run cln5 cubrid cleanfiledb -C -o "$OUT/nodir/x" "$DB"
run cln6 cubrid cleanfiledb -C

# ---- addvoldb
run add1 cubrid addvoldb -C --db-volume-size=20M "$DB"; vols add1
run add2 cubrid addvoldb -C -p temp --db-volume-size=20M -n tv1 -F . --comment "a comment" "$DB"; vols add2; files add2-cwd "$OUT/cwd"
run add3 cubrid addvoldb -C --purpose=bad "$DB"
run add4 cubrid addvoldb -C --voltype=temp --db-volume-size=20M "$DB"; vols add4
run add5 cubrid addvoldb -C --voltype=temp -p data "$DB"
run add6 cubrid addvoldb -C --voltype=temp -n x "$DB"
run add7 cubrid addvoldb -C --voltype=bad "$DB"
run add8 cubrid addvoldb -C "$DB" 1000; vols add8
run add9 cubrid addvoldb -C --db-volume-size=1K "$DB"
run add10 cubrid addvoldb -C --db-volume-size=xx "$DB"
run add11 cubrid addvoldb -C --max-writesize-in-sec=1M --db-volume-size=20M -p index "$DB"; vols add11
run add12 cubrid addvoldb -C --db-volume-size=20M -F "$OUT/nodir" "$DB"
run add13 cubrid addvoldb -C -n "bad name" --db-volume-size=20M "$DB"
run add14 cubrid addvoldb -C -n tv1 -F "$OUT/cwd" --db-volume-size=20M "$DB"
run add15 cubrid addvoldb -C -p generic "$DB"; vols add15
run add-space cubrid spacedb -p "$DB"

# ---- tde
run tde1 cubrid tde --CS-mode -s "$DB"
run tde2 cubrid tde --CS-mode -n "$DB"
run tde3 cubrid tde --CS-mode -n --print-value "$DB"
run tde4 cubrid tde --CS-mode -s "$DB"
run tde5 cubrid tde --CS-mode -s --print-value "$DB"
run tde6 cubrid tde --CS-mode -c 1 "$DB"
run tde7 cubrid tde --CS-mode -d 1 "$DB"
run tde8 cubrid tde --CS-mode -d 0 "$DB"
run tde9 cubrid tde --CS-mode -d 7 "$DB"
run tde10 cubrid tde --CS-mode -c 7 "$DB"
run tde11 cubrid tde --CS-mode -c 1 "$DB"
run tde12 cubrid tde --CS-mode -s -n "$DB"
run tde13 cubrid tde --CS-mode "$DB"
run tde14 cubrid tde --CS-mode -c -5 "$DB"
run tde15 cubrid tde --CS-mode -s "$DB"
sql "CREATE TABLE te (a INT) ENCRYPT; INSERT INTO te VALUES (1)"
run tde16 cubrid tde --CS-mode -n "$DB"
run tde17 cubrid tde --CS-mode -c 2 "$DB"
run tde18 csql -u dba -c "SELECT a FROM te" "$DB"
# several at once: each one generates a key of its own or is refused because another holds the key file (how
# many get through differs from run to run); the keys are deleted again so that what follows starts the same
for i in 1 2 3 4 5 6; do (cd "$OUT/cwd" && cubrid tde --CS-mode -n "$DB" > "$OUT/tde19.$i" 2>&1; echo "rc=$?" >> "$OUT/tde19.$i") & done; wait
gen=$(cat "$OUT"/tde19.? | /usr/bin/grep '^SUCCESS' | sed -E 's/.*key index: ([0-9]+).*/\1/' | sort -n)
ok=0; for i in 1 2 3 4 5 6; do
  if /usr/bin/grep -q '^SUCCESS' "$OUT/tde19.$i"; then /usr/bin/grep -q '^rc=0' "$OUT/tde19.$i" && ok=$((ok + 1))
  else /usr/bin/grep -q 'Unable to mount disk volume .*_keys.* is in use by user' "$OUT/tde19.$i" && /usr/bin/grep -q '^rc=1' "$OUT/tde19.$i" && ok=$((ok + 1)); fi
done
echo "OBS tde19: 6 run, as expected $ok, generated at least one: $([ -n "$gen" ] && echo yes || echo no), every key its own index: $([ "$(echo "$gen" | sort -u | wc -l)" = "$(echo "$gen" | wc -l)" ] && echo yes || echo no)"
for k in $gen; do (cd "$OUT/cwd" && cubrid tde --CS-mode -d "$k" "$DB" >> "$OUT/tde19.del" 2>&1); done
echo "OBS tde19 deleted again: $([ "$(/usr/bin/grep -c '^SUCCESS' "$OUT/tde19.del")" = "$(echo "$gen" | wc -w)" ] && echo all || echo 'not all')"
run tde20 cubrid tde --CS-mode -s "$DB"

# ---- flashback
trids() { awk '$1 ~ /^[0-9]+$/ && NF >= 8 {print $1}' "$OUT/fb1.out"; }
echo -1 > "$OUT/in.quit"
STDIN="$OUT/in.quit" run fb1 cubrid flashback "$DB" dba.t1
T1=$(trids | sed -n 1p); T2=$(trids | sed -n 2p); T3=$(trids | sed -n 3p); echo "INFO flashback trids: $T1 $T2 $T3"
run fb2 cubrid flashback "$DB" dba.t1
printf 'abc\n99999\n%s\n' "$T2" > "$OUT/in.fb3"; STDIN="$OUT/in.fb3" run fb3 cubrid flashback --detail "$DB" dba.t1
echo "$T1" > "$OUT/in.t1"; echo "$T3" > "$OUT/in.t3"
STDIN="$OUT/in.t1" run fb4 cubrid flashback --oldest -o "$OUT/fb4.file" "$DB" dba.t1; file fb4 "$OUT/fb4.file"
STDIN="$OUT/in.t3" run fb5 cubrid flashback "$DB" dba.t1 dba.t2
STDIN="$OUT/in.t1" run fb6 cubrid flashback -u dba "$DB" dba.t1
run fb7 cubrid flashback -u nouser "$DB" dba.t1
run fb8 cubrid flashback -s 01-01-2020:00:00:00 "$DB" dba.t1
run fb9 cubrid flashback -s xx "$DB" dba.t1
run fb10 cubrid flashback -e 01-01-2020:00:00:00 -s 01-01-2021:00:00:00 "$DB" dba.t1
run fb11 cubrid flashback "$DB" dba.nosuch
run fb12 cubrid flashback "$DB" db_class
run fb13 cubrid flashback "$DB"
run fb14 cubrid flashback -o "$OUT/nodir/x" "$DB" dba.t1
run fb15 cubrid flashback "$DB" t1
# nothing typed: the prompt times out after flashback_timeout
(cd "$OUT/cwd" && sleep 9 | timeout 60 cubrid flashback "$DB" dba.t1 > "$OUT/fb16.out" 2> "$OUT/fb16.err"; echo $? > "$OUT/fb16.rc")
emit fb16 out "$OUT/fb16.out"; emit fb16 err "$OUT/fb16.err"; echo "OBS fb16 rc: $(cat "$OUT/fb16.rc")"
# two flashbacks at once: the second is a duplicated request while the first waits at its prompt
(cd "$OUT/cwd" && sleep 3 | cubrid flashback "$DB" dba.t1 > "$OUT/fb17a.out" 2> "$OUT/fb17a.err") & sleep 1
run fb17 cubrid flashback "$DB" dba.t1; wait
# the first one's end frees the request
STDIN="$OUT/in.quit" run fb18 cubrid flashback "$DB" dba.t1
# a tool that dies at its prompt frees it too
(cd "$OUT/cwd" && sleep 30 | cub_admin flashback "$DB" dba.t1 > "$OUT/fb19a.out" 2>&1) & sleep 2
pkill -9 -P $! cub_admin; pkill -9 -f "cub_admin flashback $DB" ; wait 2> /dev/null; sleep 2
STDIN="$OUT/in.quit" run fb19 cubrid flashback "$DB" dba.t1
# on a terminal the summary is paged: a key goes on, q stops the listing, and the prompt follows either way
sql "INSERT INTO t1 VALUES (11, 'k')"; sql "INSERT INTO t1 VALUES (12, 'k')"; sql "INSERT INTO t1 VALUES (13, 'k')"
sql "INSERT INTO t1 VALUES (14, 'k')"; sql "INSERT INTO t1 VALUES (15, 'k')"; sql "INSERT INTO t1 VALUES (16, 'k')"
sleep 2	# the summary's range ends at the second the tool starts in
pty() { # <case> <keys> <command...>: the command on a pseudo terminal, the keys typed into it
  local c=$1 keys=$2; shift 2
  (cd "$OUT/cwd" && { sleep 2; printf "$keys"; sleep 2; } | timeout 60 script -qec "$*" /dev/null > "$OUT/$c.out" 2>&1; echo $? > "$OUT/$c.rc")
  tr -d '\r' < "$OUT/$c.out" | sed -e 's/\x1b\[2K/<ERASE>/g' > "$OUT/$c.txt"; emit "$c" tty "$OUT/$c.txt"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"
}
pty fb20 'x-1\n' cubrid flashback "$DB" dba.t1
pty fb21 'q-1\n' cubrid flashback "$DB" dba.t1
pty fb22 "x$T1\\n" cubrid flashback "$DB" dba.t1
errlog flashback fb

# ---- checksumdb
run sum1 cubrid checksumdb "$DB"
run sum2 cubrid checksumdb -r "$DB"
run sum3 cubrid checksumdb --schema-only "$DB"
run sum4 cubrid checksumdb -c 100 -s 1 -t 5000 "$DB"
run sum5 cubrid checksumdb -r "$DB"
printf 'dba.t1\n' > "$OUT/incl.txt"
run sum6 cubrid checksumdb -i "$OUT/incl.txt" "$DB"
run sum7 cubrid checksumdb -e "$OUT/incl.txt" "$DB"
run sum8 cubrid checksumdb -i "$OUT/incl.txt" -e "$OUT/incl.txt" "$DB"
run sum9 cubrid checksumdb -i "$OUT/nofile.txt" "$DB"
run sum10 cubrid checksumdb --resume "$DB"
run sum11 cubrid checksumdb -n mysum "$DB"
run sum11a cubrid checksumdb -n dba.mysum "$DB"
run sum11b cubrid checksumdb -n u1.mysum "$DB"
REPORT="$INST/log/checksumdb_report.log"; before=$(cat "$REPORT" 2>/dev/null | wc -l)
run sum12 cubrid checksumdb -r -n dba.mysum "$DB"
tail -n +$((before + 1)) "$REPORT" > "$OUT/sum12.file" 2>/dev/null; file sum12 "$OUT/sum12.file"
before=$(cat "$REPORT" 2>/dev/null | wc -l)
run sum13 cubrid checksumdb -r -n dba.nosum "$DB"
echo "OBS sum13 report lines: $(( $(cat "$REPORT" 2>/dev/null | wc -l) - before ))"
run sum14 cubrid checksumdb --cont-on-error "$DB"
run sum15 cubrid checksumdb -c 1 "$DB"
run sum16 csql -u dba -c "SELECT class_name, COUNT(*) FROM db_ha_checksum GROUP BY class_name ORDER BY 1" "$DB"

# ---- backupdb
mkdir -p "$OUT/bk1" "$OUT/bk3" "$OUT/bk4" "$OUT/bk5" "$OUT/bk6" "$OUT/bk7" "$OUT/bk8"
run bk1 cubrid backupdb -D "$OUT/bk1" "$DB"; files bk1 "$OUT/bk1"; errlog backupdb bk1
run bk2 cubrid backupdb -D "$OUT/bk1" -l 1 -o vb.txt "$DB"; files bk2 "$OUT/bk1"; file bk2 "$OUT/cwd/vb.txt"
run bk3 cubrid backupdb -C -D "$OUT/bk3" --no-check --no-compress -t 2 -r -o "$OUT/bk3.file" "$DB"; files bk3 "$OUT/bk3"; file bk3 "$OUT/bk3.file"
run bk4 cubrid backupdb -C -D "$OUT/bk4" -k -z --sleep-msecs=1 "$DB"; files bk4 "$OUT/bk4"
run bk5 cubrid backupdb -C -D "$OUT/bk5" -l 2 "$DB"; files bk5 "$OUT/bk5"
run bk6 cubrid backupdb -C -D "$OUT/nodir" "$DB"
run bk7 cubrid backupdb -C -D "$OUT/tables.txt" "$DB"
run bk8 cubrid backupdb -C -l 5 "$DB"
run bk9 cubrid backupdb -C -t -5 "$DB"
run bk10 cubrid backupdb -C -e -D "$OUT/bk5" "$DB"; files bk10 "$OUT/bk5"
(cd "$OUT/cwd" && mkdir rel && timeout 90 cubrid backupdb -C -D rel "$DB" < /dev/null > "$OUT/bk11.out" 2> "$OUT/bk11.err"; echo $? > "$OUT/bk11.rc")
emit bk11 out "$OUT/bk11.out"; emit bk11 err "$OUT/bk11.err"; echo "OBS bk11 rc: $(cat "$OUT/bk11.rc")"; files bk11 "$OUT/cwd/rel"
run bk12 cubrid backupdb -C "$DB"; vols bk12
mkfifo "$OUT/bk.fifo"; cat "$OUT/bk.fifo" > "$OUT/bk13.stream" & 
run bk13 cubrid backupdb -C -D "$OUT/bk.fifo" "$DB"; wait; echo "OBS bk13 stream: $([ -s "$OUT/bk13.stream" ] && echo nonempty || echo empty)"
run bk14 cubrid backupdb -C -k -D "$OUT/bk.fifo" "$DB"
run bk15 cubrid backupdb -C -o "$OUT/nodir/x" -D "$OUT/bk6" "$DB"; files bk15 "$OUT/bk6"
# a directory that holds a backup: the server asks before it removes it
echo y > "$OUT/in.y"; echo n > "$OUT/in.n"; printf 'maybe\nyes\n' > "$OUT/in.maybe"
STDIN="$OUT/in.n" run bk20 cubrid backupdb -C --no-check -D "$OUT/bk1" "$DB"; files bk20 "$OUT/bk1"
STDIN="$OUT/in.y" run bk21 cubrid backupdb -C --no-check -D "$OUT/bk1" "$DB"; files bk21 "$OUT/bk1"
STDIN="$OUT/in.maybe" run bk22 cubrid backupdb -C --no-check -D "$OUT/bk1" "$DB"; files bk22 "$OUT/bk1"
run bk23 cubrid backupdb -C --no-check -D "$OUT/bk1" "$DB"; files bk23 "$OUT/bk1"
# SIGINT stops the server's backup; what it had written is removed
(cd "$OUT/cwd" && timeout --preserve-status -s INT 3 cub_admin backupdb --sleep-msecs=100 --no-check -D "$OUT/bk7" "$DB" < /dev/null > "$OUT/bk16.out" 2> "$OUT/bk16.err"; echo $? > "$OUT/bk16.rc")
emit bk16 out "$OUT/bk16.out"; emit bk16 err "$OUT/bk16.err"; echo "OBS bk16 rc: $(cat "$OUT/bk16.rc")"; sleep 2; files bk16 "$OUT/bk7"
run bk16-after cubrid tranlist -s "$DB"
# the libraries a running tool maps; then the tool dies: the server gives the backup up
(cd "$OUT/cwd" && exec cub_admin backupdb --sleep-msecs=100 --no-check -D "$OUT/bk8" "$DB" > "$OUT/bk17.out" 2>&1 < /dev/null) & MP=$!; sleep 3
echo "INFO maps: libcubridcs=$(/usr/bin/grep -c 'libcubridcs' /proc/$MP/maps 2>/dev/null) libcubridsa=$(/usr/bin/grep -c 'libcubridsa' /proc/$MP/maps 2>/dev/null)"
kill -9 $MP; wait $MP 2>/dev/null; sleep 15
files bk17 "$OUT/bk8"
run bk17-after cubrid tranlist -s "$DB"
run bk18 cubrid backupdb -C --no-check -D "$OUT/bk8" "$DB"; files bk18 "$OUT/bk8"
# a backup while another runs
(cd "$OUT/cwd" && cub_admin backupdb --sleep-msecs=50 --no-check -D "$OUT/bk7" "$DB" > "$OUT/bk19a.out" 2>&1 < /dev/null) & sleep 2
run bk19 cubrid backupdb -C --no-check -D "$OUT/bk6" "$DB"
run bk19-tde cubrid tde --CS-mode -s "$DB"
wait; emit bk19a out "$OUT/bk19a.out"; files bk19 "$OUT/bk7"

# ---- common
run err1 cubrid checkdb -C nodb_u1
run err2 cubrid checkdb
run err3 cubrid checkdb -C "$DB@localhost"
run err4 cubrid backupdb -C -D "$OUT/bk6" "$DB@$(hostname)"
TMO=30 run remote1 cubrid checkdb -C "$DB@192.0.2.1"	# differs until the remote path exists (#682)
run cs-only1 cubrid flashback -S "$DB" dba.t1
run cs-only2 cubrid checksumdb -S "$DB"

# DBA has a password: a given one is checked; without one the local utilities still run; tde and flashback ask
sql "ALTER USER dba PASSWORD 'u1pw'"; PW=u1pw
for u in "checkdb -C" "vacuumdb -C --dump -o /dev/null" "cleanfiledb -C -o /dev/null" "addvoldb -C --db-volume-size=20M" "backupdb -C --no-check -D $OUT/bk6" "tde --CS-mode -s" "checksumdb -r"; do
  n=${u%% *}
  run pw-$n-none cubrid $u "$DB"
  run pw-$n-good cubrid $u --dba-password=u1pw "$DB"
  run pw-$n-bad cubrid $u --dba-password=wrong "$DB"
done
STDIN="$OUT/in.quit" run pw-flashback-none cubrid flashback "$DB" dba.t1
STDIN="$OUT/in.quit" run pw-flashback-good cubrid flashback --dba-password=u1pw "$DB" dba.t1
STDIN="$OUT/in.quit" run pw-flashback-bad cubrid flashback --dba-password=wrong "$DB" dba.t1
sql "ALTER USER dba PASSWORD ''"; PW=

"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
for u in "checkdb -C" "vacuumdb -C --dump" "cleanfiledb -C" "addvoldb -C" "backupdb -C" "tde --CS-mode -s" "checksumdb"; do
  run down-${u%% *} cubrid $u "$DB"
done
run down-flashback cubrid flashback "$DB" dba.t1
# standalone runs are not touched by the move
mkdir -p "$OUT/bksa"
run sa1 cubrid checkdb -S "$DB"
run sa2 cubrid backupdb -S -D "$OUT/bksa" "$DB"; files sa2 "$OUT/bksa"
run sa3 cubrid addvoldb -S --db-volume-size=20M "$DB"
run sa4 cubrid cleanfiledb -S "$DB"
run sa5 cubrid tde -s "$DB"
run sa6 cubrid vacuumdb -S "$DB"
vols end

cores_after=$(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2)
echo "INFO cores: $cores_before -> $cores_after"
echo "INFO fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12) sa $(sha256sum "$INST/lib/libcubridsa.so" | cut -c1-12)"
echo "INFO out: $OUT"
