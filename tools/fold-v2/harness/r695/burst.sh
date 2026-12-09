#!/bin/bash
# burst.sh <install> — map ticket #695: N local csql started at once (N from BURSTS, default "200 500"), on a
# running server and on one stopped for 2 s at the start of the burst (SIGSTOP, SIGCONT): how many connect, how
# many fail, the longest one. The head is probe_stop.sh's. The same script on a develop install is the baseline.
# SESSCONF must allow the sessions (max_clients).
set -u
INST="${1:?install}"; DB=r693
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
HERE=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws695/probe
OUT=$HERE/out-${TAG:-x}-$(date +%s)
SESSCONF=${SESSCONF:-$WS/.git_ignored_dir/conf/r693.conf}
ONLY=" ${ONLY:-ld ul x} "
NS=ws695b; HOSTIP=10.97.0.1; NSIP=10.97.0.2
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

mypid() { local p; for p in $(pgrep -u "$(id -un)" -x "$1"); do [ "$(readlink /proc/$p/exe)" = "$INST/bin/$1" ] && echo $p; done | head -1; }
SP=$(mypid cub_server)
one() { local s=$(date +%s.%N); timeout 60 csql -u dba -c "select 1" $DB > "$1.out" 2>&1 < /dev/null; echo "$? $(echo "$(date +%s.%N) - $s" | bc)" > "$1.rc"; }
burst() { # burst <n> <stop seconds>
  local n=$1 d=$OUT/b-$1-$2 i; mkdir -p "$d"
  [ "$2" != 0 ] && { kill -STOP $SP; (sleep $2; kill -CONT $SP) & }
  for i in $(seq 1 $n); do one "$d/$i" & done; wait
  echo "B n=$n server stopped ${2}s: ok $(cat "$d"/*.rc | /usr/bin/grep -c '^0 '), failed $(cat "$d"/*.rc | /usr/bin/grep -c -v '^0 '), longest $(cat "$d"/*.rc | awk '{ if ($2 > m) m = $2 } END { printf "%.1f", m }')s, over 4.5s $(cat "$d"/*.rc | awk '$2 > 4.5' | wc -l); errors: $(cat "$d"/*.out | /usr/bin/grep -i 'error\|fail' | sort | uniq -c | sort -rn | head -3 | tr '\n' ';' | sed "s#$OUT#OUT#g")"
  sleep 3
}
for n in ${BURSTS:-200 500}; do burst $n 0; burst $n 2; done
"$CTL" stop "$DB" > "$OUT/mid.stop" 2>&1
echo "B fingerprint: $(sha256sum "$INST/lib/libcubrid.so.11.5" | cut -c1-12), cores $(bash /home/cubrid/dev/workspace/tools/fold-v2/harness/cores.sh CUBRID-cas-fold-v2) (before $cores_before)"
