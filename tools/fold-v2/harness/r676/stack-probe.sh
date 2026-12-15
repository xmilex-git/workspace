#!/bin/bash
# stack-probe.sh <install> <tag>: starts the mem-probe database and broker of <tag> (run inlist-probe.sh first), opens a
# JDBC session that holds 5 s, and prints: cub_server's and every cub_cas's "Max stack size", and for a fold server the
# size of the stack mapping that holds a "session" thread's $sp (gdb on the live process, read only).
set -u
INST=${1:?install}; TAG=${2:?tag}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws676/mem-$TAG-hard
DB=mem676
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
(cd $WS && CONF=$WS/.git_ignored_dir/conf/ws676s1.conf CUBRID=$INST just conf > /dev/null 2>&1)
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20290
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%M676]
SERVICE                 =ON
BROKER_PORT             =20200
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =20291
LOG_DIR                 =$OUT/sql_log
ERROR_LOG_DIR           =$OUT/error_log
KEEP_CONNECTION         =AUTO
EOC
trap 'cubrid broker stop > /dev/null 2>&1 < /dev/null; "$CTL" stop "$DB" > /dev/null 2>&1; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"' EXIT
"$CTL" start "$DB" > "$OUT/stack-start.out" 2>&1; cubrid broker start > /dev/null 2>&1 < /dev/null; sleep 2
java -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" Mem676 127.0.0.1 20200 $DB u1 psize > "$OUT/stack-client.out" 2>&1 &
sleep 3
SP=$(pgrep -u "$USER" -f "cub_server $DB\$" | head -1)
echo "cub_server pid $SP: $(grep 'Max stack size' /proc/$SP/limits)"
for p in $(pgrep -u "$USER" -x cub_cas); do [ "$(readlink /proc/$p/exe | cut -c1-${#INST})" = "$INST" ] && echo "cub_cas pid $p: $(grep 'Max stack size' /proc/$p/limits)"; done
# the session threads' stack bounds as glibc set them (pthread_getattr_np in the inferior)
timeout 90 gdb -batch -nx -p $SP -ex 'info threads' > "$OUT/stack-threads.out" 2>&1
n=$(grep '"session"' "$OUT/stack-threads.out" | head -1 | sed 's/^\*//' | awk '{print $1}')
echo "gdb thread $n: $(grep '"session"' "$OUT/stack-threads.out" | head -1 | cut -c1-80)"
timeout 90 gdb -batch -nx -p $SP -ex "thread $n" -ex 'p/x $sp' -ex 'info proc mappings' > "$OUT/stack-map.out" 2>&1
addr=$(grep -o '^\$1 = 0x[0-9a-f]*' "$OUT/stack-map.out" | grep -o '0x[0-9a-f]*')
awk -v a="$addr" 'BEGIN{x=strtonum(a)} $1 ~ /^0x/ {lo=strtonum($1); hi=strtonum($2); if (x>=lo && x<hi) printf "session sp %s in %s-%s size %d KB\n", a, $1, $2, (hi-lo)/1024; else if (hi<=x && x-hi<4096*1024) prev=$0}' "$OUT/stack-map.out"
wait
