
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
