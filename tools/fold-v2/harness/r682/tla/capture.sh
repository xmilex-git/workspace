#!/bin/bash
# capture.sh <instrumented install> <dbdir> <db> <session conf> — map ticket #682: records TLATRACE runs of the
# remote adoption path for docs/tla/CBRD-27430-remote (MasterAdoptTrace). The install is the optdebug build of
# the worktree with tools/fold-v2/harness/r682/tla/instrument.py applied. Runs: lifecycle, abort, master, refuse.
# The "other host" is a network namespace, as in ../probe_admission.sh. Needs sudo. Run under the fold gate lock.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; SESSCONF="${4:?session conf}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RAW=$WS/tools/fold-v2/harness/r682/raw_client.py
TDIR=$WS/docs/tla/CBRD-27430-remote/traces
NS=ws682; HOSTIP=10.82.0.1; NSIP=10.82.0.2
OUT=$WS/.git_ignored_dir/scratch/ws682/trace/out-$(date +%s)
mkdir -p "$OUT/cwd" "$TDIR"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
PORT=$(sed -n 's/^cubrid_port_id=//p' "$SESSCONF")
cleanup() {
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
cat > "$OUT/in_ns.sh" <<EOS
#!/bin/bash
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:\$PATH" LD_LIBRARY_PATH="$INST/lib:\${LD_LIBRARY_PATH:-}"
echo \$\$ > "$OUT/tool.pid"
cd "$OUT/cwd" && exec "\$@"
EOS
chmod +x "$OUT/in_ns.sh"
far() { /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" timeout 60 "$OUT/in_ns.sh" "$@" < /dev/null >> "$OUT/far.out" 2>&1; }
raw() { /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" /usr/bin/python3 -I "$RAW" $HOSTIP "$PORT" "$@" >> "$OUT/far.out" 2>&1; }
mark() { echo "TLATRACE $(/usr/bin/python3 -I -c 'import time; print(int(time.clock_gettime(time.CLOCK_MONOTONIC) * 1000000000))') $1" >> "$R682_TLATRACE"; }
master_pid() { for p in $(pgrep -u "$(id -u)" -x cub_master); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/cub_master" ] && echo $p; done; }
conf() { (cd $WS && CONF=$1 CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }; }
start() { "$CTL" start "$DB" > "$OUT/start.$1" 2>&1 || { echo "ABORT: start $1"; tail -3 "$OUT/start.$1"; exit 2; }; }
stop() { "$CTL" stop "$DB" > "$OUT/stop.$1" 2>&1; }

conf "$SESSCONF"

# lifecycle: a silent peer, a cancel that names nobody, a served tool, a database cub_master does not have, a second
# served tool (the descriptor number comes back), then the server stops under a running tool
export R682_TLATRACE="$TDIR/lifecycle.log"; rm -f "$R682_TLATRACE"
start lifecycle
raw "$DB" silent
raw "$DB" badcancel
far cubrid lockdb "$DB@$HOSTIP"
raw nodb682 connect 7
far csql -u dba -c "SELECT 1" "$DB@$HOSTIP"
far cubrid statdump -i 1 "$DB@$HOSTIP" &
sleep 3
stop lifecycle; wait
echo "lifecycle: $(/usr/bin/grep -c TLATRACE "$R682_TLATRACE") events"

# abort: the server stops between a session's start (seat, thread) and its registry entry
export R682_TLATRACE="$TDIR/abort.log"; rm -f "$R682_TLATRACE"
export R682_TLA_PREP_SLEEP_MS=6000
start abort
far cubrid lockdb "$DB@$HOSTIP" &
sleep 2
stop abort; wait
unset R682_TLA_PREP_SLEEP_MS
echo "abort: $(/usr/bin/grep -c TLATRACE "$R682_TLATRACE") events"

# master: cub_master dies under a running session; the server registers with the new one and serves again
export R682_TLATRACE="$TDIR/master.log"; rm -f "$R682_TLATRACE"
start master
far cubrid statdump -i 1 "$DB@$HOSTIP" &
sleep 3
MP=$(master_pid); mark MasterCrash; kill -9 "$MP"
sleep 2
mark MasterRestart; (cd "$OUT" && cub_master > "$OUT/master.restart" 2>&1 < /dev/null)
for i in $(seq 1 30); do /usr/bin/grep -q 'LinkUp' <(tail -n +2 "$R682_TLATRACE" | /usr/bin/grep -A1000 MasterRestart) && break; sleep 1; done
far cubrid lockdb "$DB@$HOSTIP"
kill -INT "$(cat "$OUT/tool.pid")" 2> /dev/null
stop master; wait
echo "master: $(/usr/bin/grep -c TLATRACE "$R682_TLATRACE") events"

# refuse: access_ip_control turns the other host away before a channel is made
export R682_TLATRACE="$TDIR/refuse.log"; rm -f "$R682_TLATRACE"
printf '[@%s]\n127.0.0.1\n' "$DB" > "$OUT/acl.txt"
{ cat "$SESSCONF"; printf 'access_ip_control=yes\naccess_ip_control_file=%s\n' "$OUT/acl.txt"; } > "$OUT/acl.conf"
conf "$OUT/acl.conf"
start refuse
far cubrid lockdb "$DB@$HOSTIP"
stop refuse
echo "refuse: $(/usr/bin/grep -c TLATRACE "$R682_TLATRACE") events"
echo "out dir: $OUT"
