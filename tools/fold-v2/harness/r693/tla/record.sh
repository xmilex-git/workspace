#!/bin/bash
# record.sh: runs of the instrumented build (cas-fold-v2 #693 + TLATRACE, instrument.py) for
# docs/tla/CBRD-27430-files. Every tool runs in a network namespace against <db>@HOSTIP, as in ../smoke_r693.sh.
# One server start per run: what a run injects is the server's environment (instrument.py): a delay before a
# frame of the writer (CUBRID_TLA_W_DELAY_MS), an interrupt of the request's transaction with its connection left
# open (CUBRID_TLA_INTR_MS; killtran also shuts the session's read side down, which the waiting thread sees as the
# connection's end), file operations the tool's command line did not ask for (CUBRID_TLA_PROBE_FILE).
set -u
WS=/home/cubrid/dev/workspace; T=$WS/.git_ignored_dir/scratch/fold-v2/r693/tla
INST=${INST:-$HOME/optdebug/CUBRID-cas-fold-v2-tla693}
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=r693; OUT=$T/run-$(date +%s); mkdir -p "$OUT/db/$DB" "$OUT/cwd" "$T/traces"
NS=ws693; HOSTIP=10.93.0.1; NSIP=10.93.0.2; TGT="$DB@$HOSTIP"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid"; exit 2; }
export CUBRID_TLA_TRACE_FILE="$OUT/trace.log"
cp "$INST/conf/cubrid.conf" "$OUT/inst.conf.bak"
cleanup() {
  "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/inst.conf.bak" "$INST/conf/cubrid.conf"
  /usr/bin/sudo /usr/sbin/ip netns del $NS > /dev/null 2>&1; /usr/bin/sudo /usr/sbin/ip link del ${NS}h > /dev/null 2>&1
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
# (FSIZE: the tool's files end at that many kilobytes, a write past it fails with EFBIG)
cat > "$OUT/ns.sh" <<EOF
#!/bin/bash
cd "\$1" || exit 97; shift
if [ -n "\${FSIZE:-}" ]; then trap '' XFSZ; ulimit -f "\$FSIZE"; fi
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:\$PATH"
exec "\$@"
EOF
chmod +x "$OUT/ns.sh"
far() { /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" FSIZE="${FSIZE:-}" "$OUT/ns.sh" "$PWD" "$@"; }
# toolpid: the tool a far in the background started: the cub_admin inside the namespace (other sessions and
# containers of this user run tools too, and sudo does not hand a kill -9 on)
toolpid() { local i p; for i in $(seq 1 100); do for p in $(/usr/bin/sudo /usr/sbin/ip netns pids $NS 2> /dev/null); do [ "$(cat /proc/$p/comm 2> /dev/null)" = cub_admin ] && { echo "$p"; return; }; done; sleep 0.05; done; echo 0; }
contall() { local c; for c in $(pgrep -P "$1"); do contall "$c"; done; /usr/bin/sudo kill -CONT "$1" 2> /dev/null; }
(cd $WS && CONF=$WS/.git_ignored_dir/conf/r693.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
# tt: about 3 blocks of a megabyte; ts: one small block; tl: the table a load fills
csql -u dba -c "CREATE TABLE tt (a INT, b VARCHAR(200)); INSERT INTO tt SELECT ROWNUM, 'row' || ROWNUM || REPEAT('x', 100) FROM db_class a, db_class b, db_class c LIMIT 25000; CREATE TABLE ts (a INT); INSERT INTO ts VALUES (1), (2), (3); CREATE TABLE tl (a INT)" "$DB" > "$OUT/sql.out" 2>&1
"$CTL" stop "$DB" > "$OUT/stop0.out" 2>&1
printf 'dba.tt\n' > "$OUT/cls"; printf 'dba.ts\n' > "$OUT/cls-small"
{ echo '%class [tl] ([a])'; seq 1 2000; } > "$OUT/obj"
printf '%%class [tl] ([a])\n1\n' > "$OUT/obj-noread"; chmod 000 "$OUT/obj-noread"

start() { # <name> <delay ms> [<interrupt after ms>]
  : > "$OUT/trace.log"
  if [ -n "$2" ]; then export CUBRID_TLA_W_DELAY_MS=$2; else unset CUBRID_TLA_W_DELAY_MS; fi
  if [ -n "${3:-}" ]; then export CUBRID_TLA_INTR_MS=$3; else unset CUBRID_TLA_INTR_MS; fi
  "$CTL" start "$DB" > "$OUT/start-$1.out" 2>&1 || { echo "ABORT: start $1"; exit 2; }
}
finish() { # <name>
  "$CTL" stop "$DB" > "$OUT/stop-$1.out" 2>&1
  /usr/bin/grep TLATRACE "$OUT/trace.log" > "$T/traces/$1.log"
  echo "  $1: $(wc -l < "$T/traces/$1.log") events: $(sed -E 's/.* p=(.) a=([A-Za-z]*) ?(.*)/\1.\2.\3/' "$T/traces/$1.log" | sed -E 's/(k|out|res|closed)=//' | sort | uniq -c | awk '{printf "%s:%s ", $2, $1}')"
}
ul() { # <name> <class list> <options...>: an unload with two extractors, in the foreground
  local name=$1 cls=$2 d="$OUT/ul-$1"; shift 2; mkdir -p "$d"
  (cd "$OUT/cwd" && far timeout 120 cub_admin unloaddb -C -O "$d" --thread-count 2 -i "$cls" --input-class-only -d "$@" "$TGT" > "$OUT/$name.out" 2>&1; echo "  run $name rc=$? $(tail -1 "$OUT/$name.out" | cut -c1-100)")
}
# stopped <name> <class list> <stop after s>: the tool is stopped inside the writer's delay, the server interrupts
# the request (CUBRID_TLA_INTR_MS) and the tool goes on: with a block larger than the connection's buffers the
# writer's send is given up, with a small one its wait for the answer
stopped() {
  local name=$1 cls=$2 d="$OUT/ul-$1" tp mp; mkdir -p "$d"
  (cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$d" --thread-count 2 -i "$cls" --input-class-only -d "$TGT" > "$OUT/$name.out" 2>&1; echo "  run $name rc=$? $(tail -1 "$OUT/$name.out" | cut -c1-100)") & mp=$!
  sleep "$3"; tp=$(toolpid); kill -STOP "$tp"; sleep 10
  kill -CONT "$tp"; contall $mp; wait $mp
}

start ok ""; ul ok "$OUT/cls"; finish ok
# the gauge of a verbose unload is an output frame of the session's thread while the writer works
start verbose 1500; ul verbose "$OUT/cls" -v; finish verbose
# a write that fails on the tool's host: the session's own first write (/dev/full), a later block of the writer
# (the file size limit of the tool)
start full ""; mkdir -p "$OUT/ul-full"; ln -s /dev/full "$OUT/ul-full/${DB}@${HOSTIP}_objects"; ul full "$OUT/cls"; finish full
start wfull ""; FSIZE=1500 ul wfull "$OUT/cls"; finish wfull
start sendstop 3000 7000; stopped sendstop "$OUT/cls" 2; finish sendstop
start waitstop 3000 7000; stopped waitstop "$OUT/cls-small" 2; finish waitstop
# the tool is killed inside the writer's delay
start killed 3000
mkdir -p "$OUT/ul-killed"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$OUT/ul-killed" --thread-count 2 -i "$OUT/cls" --input-class-only -d "$TGT" > "$OUT/killed.out" 2>&1) & MP=$!
sleep 2; kill -9 "$(toolpid)"; wait $MP; sleep 5; finish killed
# killtran of a running tool: the session's read side is shut down
start killtran 3000
mkdir -p "$OUT/ul-killtran"
(cd "$OUT/cwd" && far cub_admin unloaddb -C -O "$OUT/ul-killtran" --thread-count 2 -i "$OUT/cls" --input-class-only -d "$TGT" > "$OUT/killtran.out" 2>&1; echo "  run killtran rc=$? $(tail -1 "$OUT/killtran.out" | cut -c1-100)") & MP=$!
sleep 2; idx=$(cubrid tranlist -s "$DB" 2> /dev/null | awk '$0 ~ /unloaddb/ { sub(/\(.*/, "", $1); print $1; exit }')
cubrid killtran -i "${idx:-9999}" -f "$DB" > "$OUT/killtran.kill" 2>&1; wait $MP; finish killtran
# loads: every file is read by the session's thread
start load ""
(cd "$OUT/cwd" && far timeout 120 cub_admin loaddb -C -u dba -d "$OUT/obj" "$TGT" > "$OUT/load.out" 2>&1; echo "  run load rc=$? $(tail -1 "$OUT/load.out" | cut -c1-100)")
finish load
start loaderr ""
(cd "$OUT/cwd" && far timeout 120 cub_admin loaddb -C -u dba -d "$OUT/obj-noread" "$TGT" > "$OUT/loaderr.out" 2>&1; echo "  run loaderr rc=$? $(tail -1 "$OUT/loaderr.out" | cut -c1-100)")
finish loaderr
chmod 644 "$OUT/obj-noread"
# probe: operations the command line did not ask for, sent before the unload's first one; the tool's answers
d="$OUT/ul-probe"; mkdir -p "$d"; P="$DB@$HOSTIP"
cat > "$OUT/probe.txt" <<EOF
1 2 /etc/hostname
1 1 $OUT/evil
5 0 $OUT/obj
6 0 /etc/hostname
7 0 $OUT/evil
1 1 $OUT/cls-small
5 0 $OUT/cls-small
1 1 $d/${P}_/../../evil
1 2 $d/hf
1 2 $OUT/cls-small
1 1 $d/${P}_probe
7 0 $d/hf
EOF
export CUBRID_TLA_PROBE_FILE="$OUT/probe.txt"; start probe ""
(cd "$OUT/cwd" && far timeout 120 cub_admin unloaddb -C -O "$d" -i "$OUT/cls-small" --input-class-only --hash-file "$d/hf" -d "$TGT" > "$OUT/probe.out" 2>&1; echo "  run probe rc=$? $(tail -1 "$OUT/probe.out" | cut -c1-100)")
"$CTL" stop "$DB" > "$OUT/stop-probe.out" 2>&1; unset CUBRID_TLA_PROBE_FILE
/usr/bin/grep TLAPROBE "$OUT/trace.log" | sed -E -e "s#$OUT#OUT#g" -e 's/ seq=[0-9]+ p=S probe / /' -e "s#$P#PREFIX#g" > "$T/probe.txt"
echo "PROBE files: evil $([ -e "$OUT/evil" ] && echo made || echo none), class list $(tr '\n' ' ' < "$OUT/cls-small"), object file $([ -e "$OUT/obj" ] && echo kept || echo gone), probe $([ -e "$d/${P}_probe" ] && echo made || echo none), hash file $([ -e "$d/hf" ] && echo left || echo none)" >> "$T/probe.txt"
cat "$T/probe.txt"
echo "cores: $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2); out $OUT"
