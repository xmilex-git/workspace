#!/bin/bash
# probe_admission.sh <install> <dbdir> <db> <session conf> — map ticket #682: what a build does with db@host
# connections by where they come from and whether they carry the password. The "other host" is a network
# namespace (NS) whose address NSIP is not one of this host's; the server is reached at HOSTIP (the veth's host
# end). Every case prints OBS lines (stdout, stderr, exit status) with numbers replaced, so the same script on
# the build before a change is the baseline. Sets a DBA password for one phase and restores it; rewrites the
# install's cubrid.conf from the session conf and restores it. Needs sudo for the namespace.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; SESSCONF="${4:?session conf}"
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
NS=ws682; HOSTIP=10.82.0.1; NSIP=10.82.0.2
LANIP=$(/usr/sbin/ip -4 -o addr show eth0 | awk '{sub(/\/.*/, "", $4); print $4; exit}')
OUT=$WS/.git_ignored_dir/scratch/ws682/probe/out-${TAG:-x}-$(date +%s)
mkdir -p "$OUT/cwd"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"
PW_SET=0
cleanup() {
  [ "$PW_SET" = 1 ] && csql -u dba -p r682pw -c "ALTER USER dba PASSWORD ''" "$DB" > "$OUT/pw.restore" 2>&1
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

(cd $WS && CONF=$SESSCONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; tail -3 "$OUT/start.out"; exit 2; }
echo "INFO install: $INST  libcubrid: $(sha256sum "$INST"/lib/libcubrid.so.11.5 | cut -c1-12)"
echo "INFO host address $LANIP, namespace peer $NSIP -> $HOSTIP"
echo "INFO server: $(cubrid paramdump "$DB" 2> /dev/null | /usr/bin/grep -m1 '^use_system_malloc'), MALLOC_CHECK_=${MALLOC_CHECK_:-unset}"

# the command of a case, run inside the namespace as this user
cat > "$OUT/in_ns.sh" <<EOF
#!/bin/bash
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:\$PATH" LD_LIBRARY_PATH="$INST/lib:\${LD_LIBRARY_PATH:-}"
echo \$\$ > "$OUT/tool.pid"
cd "$OUT/cwd" && exec "\$@"
EOF
chmod +x "$OUT/in_ns.sh"

norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/[0-9]+(\.[0-9]+)*/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g'; }
emit() { norm < "$3" | /usr/bin/grep -v '^ *$' | head -${LINES_MAX:-6} | sed "s/^/OBS $1 $2: /"; }
# here <case> <cmd...>: from this host; far <case> <cmd...>: from the namespace
here() { local c=$1; shift
  (cd "$OUT/cwd" && timeout 30 "$@" < /dev/null > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"; }
far() { local c=$1; shift
  /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" timeout 30 "$OUT/in_ns.sh" "$@" < /dev/null > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc"
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"; }

csql -u dba -c "DROP TABLE IF EXISTS r682t; CREATE TABLE r682t (a INT); INSERT INTO r682t VALUES (682)" "$DB" > "$OUT/setup" 2>&1

csql -u dba -c "DROP TABLE IF EXISTS r682l; CREATE TABLE r682l (a INT)" "$DB" >> "$OUT/setup" 2>&1
printf '%%class r682l (a)\n1\n2\n' > "$OUT/l.obj"

phase() { # <tag>: the cases, with the DBA password as it is now; PWOPT is what a caller who knows it passes
  local t=$1
  far  $t-far-csql        csql -u dba $PWOPT -c "SELECT a FROM r682t" "$DB@$HOSTIP"
  far  $t-far-csql-nopw   csql -u dba -c "SELECT a FROM r682t" "$DB@$HOSTIP"
  far  $t-far-csql-badpw  csql -u dba -p wrong -c "SELECT a FROM r682t" "$DB@$HOSTIP"
  far  $t-far-csql-sysadm csql -u dba $PWOPT --sysadm -c "SELECT a FROM r682t" "$DB@$HOSTIP"
  far  $t-far-csql-ro     csql -u dba $PWOPT --read-only -c "INSERT INTO r682t VALUES (1)" "$DB@$HOSTIP"
  far  $t-far-lockdb      cubrid lockdb "$DB@$HOSTIP"
  far  $t-far-tranlist    cubrid tranlist -s "$DB@$HOSTIP"
  far  $t-far-killtran    cubrid killtran $KPWOPT --kill-transaction-index=9999 --force "$DB@$HOSTIP"
  far  $t-far-killtran-badpw cubrid killtran --dba-password=wrong --kill-transaction-index=9999 --force "$DB@$HOSTIP"
  far  $t-far-statdump    cubrid statdump "$DB@$HOSTIP"
  far  $t-far-plandump    cubrid plandump "$DB@$HOSTIP"
  far  $t-far-paramdump   cubrid paramdump "$DB@$HOSTIP"
  far  $t-far-acldb       cubrid acldb "$DB@$HOSTIP"
  far  $t-far-spacedb     cubrid spacedb "$DB@$HOSTIP"
  far  $t-far-changemode  cubrid changemode "$DB@$HOSTIP"
  far  $t-far-rkcheck     cubrid rkcheck "$DB@$HOSTIP"
  far  $t-far-checkdb     cubrid checkdb -C "$DB@$HOSTIP"
  far  $t-far-vacuumdb    cubrid vacuumdb -C --dump "$DB@$HOSTIP"
  far  $t-far-tranlist-f  cubrid tranlist -f "$DB@$HOSTIP"
  far  $t-far-compactdb   cubrid compactdb -C $KPWOPT "$DB@$HOSTIP"
  far  $t-far-loaddb      cubrid loaddb -C -u dba $PWOPT -d "$OUT/l.obj" "$DB@$HOSTIP"
  far  $t-far-loaddb-check csql -u dba $PWOPT -c "SELECT COUNT(*) FROM r682l" "$DB@$HOSTIP"
  far  $t-far-unloaddb    cubrid unloaddb -C -u dba $PWOPT --output-prefix=ul$t "$DB@$HOSTIP"
  echo "OBS $t-far-unloaddb files: $(ls "$OUT/cwd" | /usr/bin/grep "^ul$t" | sort | tr '\n' ' ')"
  here $t-lan-lockdb      cubrid lockdb "$DB@$LANIP"
  here $t-lan-csql-nopw   csql -u dba -c "SELECT a FROM r682t" "$DB@$LANIP"
  here $t-lan-csql-sysadm-nopw csql -u dba --sysadm -c "SELECT a FROM r682t" "$DB@$LANIP"
  here $t-lan-statdump    cubrid statdump "$DB@$LANIP"
}

# farint <case> <seconds> <cmd...>: from the namespace, SIGINT after <seconds>; how it ended and how soon
farint() { local c=$1 after=$2; shift 2
  local t0=$(date +%s)
  /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" timeout 60 "$OUT/in_ns.sh" "$@" < /dev/null > "$OUT/$c.out" 2> "$OUT/$c.err" &
  local bg=$!
  sleep "$after"; kill -INT "$(cat "$OUT/tool.pid")" 2> /dev/null
  wait $bg; echo $? > "$OUT/$c.rc"
  local dt=$(( $(date +%s) - t0 ))
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"
  echo "OBS $c ended: $([ $dt -lt 15 ] && echo soon || echo late)"; }
RAW=$WS/tools/fold-v2/harness/r682/raw_client.py
PORT=$(sed -n 's/^cubrid_port_id=//p' "$SESSCONF")
rawfar()  { local c=$1; shift; echo "OBS $c raw: $(/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" /usr/bin/python3 -I "$RAW" $HOSTIP "$PORT" "$DB" "$@" 2>&1 | tail -1)"; }
rawhere() { local c=$1; shift; echo "OBS $c raw: $(/usr/bin/python3 -I "$RAW" $LANIP "$PORT" "$DB" "$@" 2>&1 | tail -1)"; }

PWOPT=""; KPWOPT=""
phase nopw
# a tool's Ctrl-C from another host
farint int-far-csql 3 csql -u dba -c "SELECT SLEEP(30)" "$DB@$HOSTIP"
farint int-far-statdump 3 cubrid statdump -i 1 "$DB@$HOSTIP"
# the first frame of a handed-over connection: nothing, a broker's op, a cancel that names no session
rawfar raw-far-silent silent
rawfar raw-far-hello hello
rawfar raw-far-badcancel badcancel
rawfar raw-far-nosidcancel nosidcancel
rawfar raw-far-copier connect 9
rawhere raw-lan-copier connect 9
# a utility request on a session of a user outside the DBA group, and of DBA
rawfar raw-far-util-public utility 7 public
rawfar raw-far-util-dba utility 7 dba
# a request whose files the server opens, on a session that did not come by the local socket
echo "OBS raw-far-util-unloaddb raw: $(/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" RAW_UTIL=unloaddb /usr/bin/python3 -I "$RAW" $HOSTIP "$PORT" "$DB" utility 7 dba 2>&1 | tail -1)"
echo "OBS raw-far-util-loaddb raw: $(/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" RAW_UTIL=loaddb /usr/bin/python3 -I "$RAW" $HOSTIP "$PORT" "$DB" utility 7 dba 2>&1 | tail -1)"
# loaddb and unloaddb of a user outside the DBA group, by the local socket
here loc-unloaddb-public cubrid unloaddb -C -u public --output-prefix=ulpub "$DB"
echo "OBS loc-unloaddb-public files: $(ls "$OUT/cwd" | /usr/bin/grep '^ulpub' | sort | tr '\n' ' ')"
here loc-loaddb-public cubrid loaddb -C -u public -d "$OUT/l.obj" "$DB"
here alive-after-raw csql -u dba -c "SELECT a FROM r682t" "$DB"
csql -u dba -c "ALTER USER dba PASSWORD 'r682pw'" "$DB" > "$OUT/pw.set" 2>&1 && PW_SET=1
PWOPT="-p r682pw"; KPWOPT="--dba-password=r682pw"
phase pw
# the mark "DBA on the word of my OS user" with a DBA password set: taken from this host's address only
rawfar raw-pw-far-trust connect 7 dba "" 2
rawhere raw-pw-lan-trust connect 7 dba "" 2
rawfar raw-pw-far-password connect 7 dba r682pw 0
rawfar raw-pw-far-user connect 7 public "" 0
here alive-at-end csql -u dba -p r682pw -c "SELECT a FROM r682t" "$DB"
echo "INFO out dir: $OUT"
