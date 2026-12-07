#!/bin/bash
# probe_ha.sh <install> <dbdir> <db> <session conf> — map ticket #682: the admission by address when the peer is
# an HA node. A one-node heartbeat (cubrid-diagnose P25) whose ha_replica_list names the network namespace's
# first address (NODEIP); its second address (FARIP) is no node. The DBA has a password. OBS lines as in
# probe_admission.sh. Needs sudo. Restores both confs, the password, and stops the install's cub_master.
set -u
INST="${1:?install}"; DBDIR="${2:?dbdir}"; DB="${3:?db}"; SESSCONF="${4:?session conf}"
WS=/home/cubrid/dev/workspace
RAW=$WS/tools/fold-v2/harness/r682/raw_client.py
NS=ws682; HOSTIP=10.82.0.1; NODEIP=10.82.0.2; FARIP=10.82.0.3
OUT=$WS/.git_ignored_dir/scratch/ws682/probe/out-ha-${TAG:-x}-$(date +%s)
mkdir -p "$OUT/cwd"
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.conf.bak"; cp "$INST/conf/cubrid_ha.conf" "$OUT/cubrid_ha.conf.bak"
PORT=$(sed -n 's/^cubrid_port_id=//p' "$SESSCONF")
PW_SET=0
master_pid() { for p in $(pgrep -u "$(id -u)" -x cub_master); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/cub_master" ] && echo $p; done; }
cleanup() {
  [ "$PW_SET" = 1 ] && csql -u dba -p r682pw -c "ALTER USER dba PASSWORD ''" "$DB@localhost" > "$OUT/pw.restore" 2>&1
  setsid cubrid heartbeat stop > "$OUT/hb.stop" 2>&1 < /dev/null
  for i in $(seq 1 30); do pgrep -u "$(id -u)" -f "$INST/bin/cub_server" > /dev/null || break; sleep 1; done
  MP=$(master_pid); [ -n "$MP" ] && kill -TERM $MP
  cp "$OUT/cubrid.conf.bak" "$INST/conf/cubrid.conf"; cp "$OUT/cubrid_ha.conf.bak" "$INST/conf/cubrid_ha.conf"
  /usr/bin/sudo /usr/sbin/ip netns del $NS > /dev/null 2>&1
  /usr/bin/sudo /usr/sbin/ip link del ${NS}h > /dev/null 2>&1
}
trap cleanup EXIT
/usr/bin/sudo /usr/sbin/ip netns add $NS || { echo "ABORT: netns"; exit 2; }
/usr/bin/sudo /usr/sbin/ip link add ${NS}h type veth peer name ${NS}n
/usr/bin/sudo /usr/sbin/ip link set ${NS}n netns $NS
/usr/bin/sudo /usr/sbin/ip addr add $HOSTIP/24 dev ${NS}h
/usr/bin/sudo /usr/sbin/ip link set ${NS}h up
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip addr add $NODEIP/24 dev ${NS}n
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip addr add $FARIP/24 dev ${NS}n
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip link set ${NS}n up
/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/sbin/ip link set lo up

{ cat "$SESSCONF"; echo 'ha_mode=on'; } > "$OUT/ha.conf"
(cd $WS && CONF=$OUT/ha.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
printf '[common]\nha_port_id=%s\nha_node_list=r682grp@%s\nha_replica_list=r682grp@%s\nha_db_list=%s\n' \
  "$((PORT + 36000 - 1700 + 59000 - 36000))" "$(hostname)" "$NODEIP" "$DB" > "$INST/conf/cubrid_ha.conf"
setsid cubrid heartbeat start > "$OUT/hb.start" 2>&1 < /dev/null
for i in $(seq 1 90); do cubrid changemode "$DB@localhost" 2> /dev/null | /usr/bin/grep -q 'is active' && break; sleep 1; done
echo "INFO install: $INST  libcubrid: $(sha256sum "$INST"/lib/libcubrid.so.11.5 | cut -c1-12)"
echo "INFO mode: $(cubrid changemode "$DB@localhost" 2>&1 | tail -1)"
csql -u dba -c "DROP TABLE IF EXISTS r682t; CREATE TABLE r682t (a INT); INSERT INTO r682t VALUES (682); ALTER USER dba PASSWORD 'r682pw'" "$DB@localhost" > "$OUT/setup" 2>&1 && PW_SET=1

cat > "$OUT/in_ns.sh" <<EOS
#!/bin/bash
export CUBRID="$INST" CUBRID_DATABASES="$DBDIR" PATH="$INST/bin:\$PATH" LD_LIBRARY_PATH="$INST/lib:\${LD_LIBRARY_PATH:-}"
cd "$OUT/cwd" && exec "\$@"
EOS
chmod +x "$OUT/in_ns.sh"
norm() { sed -E -e "s#$OUT#OUT#g" -e "s#$INST#INST#g" -e 's/[0-9]+(\.[0-9]+)*/N/g' -e 's/[ \t]+/ /g' -e 's/-{3,}/---/g' -e 's/={3,}/===/g'; }
emit() { norm < "$3" | /usr/bin/grep -v '^ *$' | head -6 | sed "s/^/OBS $1 $2: /"; }
far() { local c=$1; shift
  /usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" timeout 30 "$OUT/in_ns.sh" "$@" < /dev/null > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc"
  emit "$c" out "$OUT/$c.out"; emit "$c" err "$OUT/$c.err"; echo "OBS $c rc: $(cat "$OUT/$c.rc")"; }
raw() { local c=$1 from=$2; shift 2; echo "OBS $c raw: $(/usr/bin/sudo /usr/sbin/ip netns exec $NS /usr/bin/sudo -u "$(id -un)" RAW_BIND=$from /usr/bin/python3 -I "$RAW" $HOSTIP "$PORT" "$DB" "$@" 2>&1 | tail -1)"; }

# from the HA node's address, the DBA password set and not given
far  ha-node-lockdb    cubrid lockdb "$DB@$HOSTIP"
far  ha-node-statdump  cubrid statdump "$DB@$HOSTIP"
far  ha-node-csql-nopw csql -u dba -c "SELECT a FROM r682t" "$DB@$HOSTIP"
far  ha-node-csql-pw   csql -u dba -p r682pw -c "SELECT a FROM r682t" "$DB@$HOSTIP"
raw  ha-node-trust  $NODEIP connect 7 dba "" 2
raw  ha-far-trust   $FARIP  connect 7 dba "" 2
raw  ha-node-copier $NODEIP connect 9
raw  ha-far-copier  $FARIP  connect 9
raw  ha-far-password $FARIP connect 7 dba r682pw 0
echo "INFO out dir: $OUT"
