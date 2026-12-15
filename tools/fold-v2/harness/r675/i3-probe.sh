#!/bin/bash
# i3-probe.sh <install> <tag>: one broker (B1, KEEP_CONNECTION=AUTO, MIN=MAX_NUM_APPL_SERVER=3) in front of two
# databases i3a675 and i3b675 of the same install (#675 I3, database isolation).
#  ISO0  the same with one connection to i3a675 (develop: a CAS of the three is left for i3b675).
#  ISO1  server i3a675 stopped (SIGSTOP) with the broker's channel to it up; 3 connections to i3a675 start, then
#        one connection to i3b675 is timed: does a stopped server of one database hold up another database's connect?
#  ISO2  server i3a675 stopped, then the broker restarted: the first connection to i3b675 is timed.
#        (ISO1_ROUNDS=n repeats ISO1)
#  ISO3  JOB_QUEUE_SIZE=2 of the broker with A stopped: the connections of A over 2 are refused, B connects
#  ACL2  the allowed address, acl status's LAST ACCESS TIME, and acl reload taking an address away
#  ACL   develop's ACCESS_CONTROL in [broker] of cubrid_broker.conf, a file whose [%B1] allows i3a675 only from
#        10.9.9.9 and has no line for i3b675; both are connected from 192.168.6.35 (not loopback, which the check skips).
# Needs the port claim ws675 (1700, broker 20000, shm 20092/20093); restores the install's confs.
set -u
INST=${1:?install}; TAG=${2:?tag}
WS=/home/cubrid/dev/workspace
H=$WS/tools/fold-v2/harness/r675
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws675/i3-$TAG; mkdir -p "$OUT/java" "$OUT/db"
A=i3a675; B=i3b675; IP=192.168.6.35; PORT=20000
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}" CUBRID_TMP="$OUT/tmp"
mkdir -p "$OUT/tmp"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
spid() { ps -eo pid=,args= | awk -v d="$1" '$2 ~ /cub_server$/ && $3 == d {print $1}'; }
cleanup() {
  for d in $A $B; do p=$(spid $d); [ -n "$p" ] && kill -CONT $p 2>/dev/null; done
  cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null
  for d in $A $B; do "$CTL" stop "$d" > "$OUT/stop-$d.out" 2>&1; done
  cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws675.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
# the memory check: I3_CONF_APPEND=use_system_malloc=yes, with MALLOC_CHECK_ and MALLOC_PERTURB_ in the environment
[ -z "${I3_CONF_APPEND:-}" ] || printf '%s\n' "$I3_CONF_APPEND" >> "$INST/conf/cubrid.conf"
cp "$INST/conf/cubrid.conf" "$OUT/cubrid.effective.conf"
broker_conf() {
  cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20092
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log
$1

[%B1]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =3
MAX_NUM_APPL_SERVER     =3
APPL_SERVER_SHM_ID      =20093
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
KEEP_CONNECTION         =AUTO
${2:-}
EOC
}
broker_conf ""
# a broker a failed run left would serve this run with its own conf
if cubrid broker status -b 2>/dev/null < /dev/null | grep -q " B1 \| b1 "; then echo "ABORT: broker B1 already running"; exit 2; fi
for d in $A $B; do
  if ! grep -q "^$d[[:space:]]" "$OUT/db/databases.txt" 2>/dev/null; then
    mkdir -p "$OUT/db/$d"
    (cd "$OUT/db/$d" && cubrid createdb --db-volume-size=32M --log-volume-size=32M "$d" en_US.utf8 > "$OUT/createdb-$d.out" 2>&1) || { echo "ABORT: createdb $d"; exit 2; }
  fi
done
javac -d "$OUT/java" $H/Conn.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
for d in $A $B; do "$CTL" start "$d" > "$OUT/start-$d.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start-$d.out" || { echo "ABORT: start $d"; exit 2; }; done
J="java -cp $OUT/java:$INST/jdbc/cubrid_jdbc.jar Conn"

cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; sleep 2
$J warmA 127.0.0.1 $PORT $A dba 30; $J warmB 127.0.0.1 $PORT $B dba 30
PA=$(spid $A); kill -STOP $PA
timeout 60 $J iso0-A 127.0.0.1 $PORT $A dba 30 > "$OUT/iso0-a.out" 2>&1 &
sleep 0.5
timeout 90 $J iso0-B 127.0.0.1 $PORT $B dba 60
kill -CONT $PA; wait; cat "$OUT/iso0-a.out"; sleep 1
for r in $(seq ${ISO1_ROUNDS:-1}); do
kill -STOP $PA
for i in 1 2 3; do timeout 60 $J iso1-A$i 127.0.0.1 $PORT $A dba 30 > "$OUT/iso1-a$i.out" 2>&1 & done
sleep 0.5
timeout 90 $J iso1-B 127.0.0.1 $PORT $B dba 60
kill -CONT $PA; wait; cat "$OUT"/iso1-a*.out
done

kill -STOP $PA
cubrid broker restart > "$OUT/broker-restart.out" 2>&1 < /dev/null; sleep 2
timeout 90 $J iso2-B 127.0.0.1 $PORT $B dba 60
kill -CONT $PA
timeout 60 $J iso2-A 127.0.0.1 $PORT $A dba 30

# ISO3: JOB_QUEUE_SIZE=2 with A stopped: A's third connection is refused at once, B still connects
cubrid broker stop > "$OUT/broker-stop0.out" 2>&1 < /dev/null
broker_conf "" "JOB_QUEUE_SIZE          =2"
cubrid broker start > "$OUT/broker-start0.out" 2>&1 < /dev/null; sleep 2
$J warm3A 127.0.0.1 $PORT $A dba 30; $J warm3B 127.0.0.1 $PORT $B dba 30
kill -STOP $PA
for i in 1 2 3; do timeout 60 $J iso3-A$i 127.0.0.1 $PORT $A dba 30 > "$OUT/iso3-a$i.out" 2>&1 & sleep 0.3; done
sleep 0.5
timeout 90 $J iso3-B 127.0.0.1 $PORT $B dba 60
kill -CONT $PA; wait; cat "$OUT"/iso3-a*.out
broker_conf ""

cubrid broker stop > "$OUT/broker-stop1.out" 2>&1 < /dev/null
echo 10.9.9.9 > "$OUT/ip_a.txt"
printf '[%%B1]\n%s:*:%s\n' $A "$OUT/ip_a.txt" > "$OUT/acl.txt"
broker_conf "ACCESS_CONTROL          =ON
ACCESS_CONTROL_FILE     =$OUT/acl.txt"
cubrid broker start > "$OUT/broker-start2.out" 2>&1 < /dev/null; sleep 2
cubrid broker acl status > "$OUT/acl-status.out" 2>&1 < /dev/null
timeout 60 $J acl-A-remote $IP $PORT $A dba 30
timeout 60 $J acl-B-remote $IP $PORT $B dba 30
timeout 60 $J acl-A-loopback 127.0.0.1 $PORT $A dba 30
# ACL2: the allowed address connects and shows in acl status; acl reload of a file that drops it refuses it
echo $IP > "$OUT/ip_a.txt"
cubrid broker acl reload > "$OUT/acl-reload1.out" 2>&1 < /dev/null
timeout 60 $J acl2-A-allowed $IP $PORT $A dba 30
cubrid broker acl status > "$OUT/acl-status2.out" 2>&1 < /dev/null
grep -A3 'CLIENT IP' "$OUT/acl-status2.out" | sed 's/^/ACLSTATUS /'
echo 10.9.9.9 > "$OUT/ip_a.txt"
timeout 60 $J acl2-A-before-reload $IP $PORT $A dba 30
cubrid broker acl reload > "$OUT/acl-reload2.out" 2>&1 < /dev/null
timeout 60 $J acl2-A-after-reload $IP $PORT $A dba 30
echo "TAG $TAG fingerprint $(sha256sum $INST/lib/libcubrid.so* 2>/dev/null | grep -v ' .*\.so$' | head -1 | cut -c1-12)"
