#!/bin/bash
# probe_stop.sh <install> — map ticket #695: a server or a cub_master that takes a connection and does not answer,
# and a server whose login is slow. The head (namespace, database, server) is r693/smoke_head.sh's. The same script
# on a develop install is the baseline. SLOWFN: the server function the login is held at for 8 s (gdb):
# xboot_register_client on develop, driver_session_run on the fold. Needs sudo for the namespace.
set -u
INST="${1:?install}"; DB=r693
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws695/probe
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/r693.conf}
ONLY=" ${ONLY:-ld ul x} "
NS=ws695p; HOSTIP=10.96.0.1; NSIP=10.96.0.2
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

# --- #695 probe: a server or a master that takes the connection and does not answer
mypid() { local p; for p in $(pgrep -u "$(id -un)" -x "$1"); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/$1" ] && echo $p; done | head -1; }
t() { local s=$(date +%s.%N); "$@" > "$OUT/last.out" 2>&1 < /dev/null; local rc=$?; printf 'P %s rc=%s %.1fs | %s\n' "$*" $rc $(echo "$(date +%s.%N) - $s" | bc) "$(head -c 160 "$OUT/last.out" | tr '\n' ' ' | sed "s#$OUT#OUT#g")"; }
SP=$(mypid cub_server); MP=$(mypid cub_master); echo "P pids server=$SP master=$MP"
echo "P == all up"
t timeout 40 csql -u dba -c "select 1" $DB
t far timeout 40 csql -u dba -c "select 1" $T
t far timeout 40 cubrid lockdb $T
CUBRID_CSQL_BROKER_PORT=1 t timeout 40 cubrid lockdb $DB@127.0.0.1
echo "P == server stopped (SIGSTOP)"
kill -STOP $SP
t timeout 40 csql -u dba -c "select 1" $DB
t timeout 40 cubrid lockdb $DB
t timeout 40 cubrid compactdb -C $DB
t far timeout 40 csql -u dba -c "select 1" $T
t far timeout 40 cubrid lockdb $T
t far timeout 40 cubrid compactdb -C $T
kill -CONT $SP; sleep 1
echo "P == master stopped (SIGSTOP)"
kill -STOP $MP
t timeout 40 csql -u dba -c "select 1" $DB
t timeout 40 cubrid lockdb $DB
t far timeout 40 csql -u dba -c "select 1" $T
t far timeout 40 cubrid lockdb $T
t far timeout 40 cubrid compactdb -C $T
kill -CONT $MP; sleep 1
echo "P == login held 8 s at ${SLOWFN:-none} (the connection is taken at once)"
slow() { gdb -p $SP -batch -ex "break $SLOWFN" -ex continue -ex "shell sleep 8" -ex detach > "$OUT/gdb.out" 2>&1 &
  local i; for i in $(seq 1 600); do /usr/bin/grep -q '^Continuing' "$OUT/gdb.out" && break; sleep 0.1; done
  t "$@"; wait; echo "P gdb: $(/usr/bin/grep -c '^Thread .* hit Breakpoint\|^Breakpoint 1, ' "$OUT/gdb.out") breakpoint hit"; sleep 1; }
if [ -n "${SLOWFN:-}" ]; then
  slow timeout 40 csql -u dba -c "select 1" $DB
  slow far timeout 40 cubrid lockdb $T
fi
echo "P == after"
t timeout 40 csql -u dba -c "select 1" $DB
t far timeout 40 cubrid lockdb $T
"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
echo "P fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12)"
