#!/bin/bash
# list-probe.sh <install> <tag> <kind> <N>...: for each N, one JDBC statement whose list has N values, then a small
# statement on a new connection, and whether the cub_server process is still the same one (#731):
#   in      select count(*) from t731 where id in (0,1,...,N-1)
#   values  insert into v731 values (0),(1),...,(N-1)
#   cols    select 0,1,...,N-1
#   union   select 0 union all select 1 ... union all select N-1
# A fold install serves the statement on a session thread of cub_server, a develop install on a cub_cas.
# CLAIM=<port claim> (default ws731s1): its conf gives cubrid_port_id P; the broker uses 20000+100*(P-1700) and its
# shm ids that block's +90 and +91. Restores the install's confs; two runs on one
# install at a time overwrite each other's confs.
# STACK_KB=<k>: the stack limit (ulimit -s) of cub_master and cub_server started here;
# a fold session thread gets it (cub_master must not be running yet).
# MEMCHECK=1: system malloc in the server and glibc checks in the server and the tools.
set -u
INST=${1:?install}; TAG=${2:?tag}; KIND=${3:?kind}; shift 3
[ "${MEMCHECK:-0}" = 1 ] && TAG=$TAG-mc
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws731/p-$TAG; mkdir -p "$OUT/java" "$OUT/db" "$OUT/sql_log" "$OUT/error_log"
cd "$OUT" || exit 2	# csql and cubrid write csql.err/csql.access into the cwd: never the repo root
CLAIM=${CLAIM:-ws731s1}; CONF=$WS/.git_ignored_dir/conf/$CLAIM.conf
PORT=$(sed -n 's/^cubrid_port_id=//p' "$CONF"); BP=$((20000 + (PORT - 1700) * 100))
DB=p$PORT	# a database name of its own per claim: spid () finds the server by name
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
cp -p "$INST/conf/cubrid.conf" "$INST/conf/cubrid_broker.conf" "$OUT/"
# cub_master restarts a server that crashed (auto_restart_server), so it goes down with the server, before the confs
# go back
cleanup() {
  cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null; "$CTL" stop "$DB" > "$OUT/stop.out" 2>&1
  cubrid service stop > "$OUT/service-stop.out" 2>&1 < /dev/null; cp -p "$OUT/cubrid.conf" "$OUT/cubrid_broker.conf" "$INST/conf/"
}
trap cleanup EXIT
(cd $WS && CONF=$CONF CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
if [ "${MEMCHECK:-0}" = 1 ]; then
  printf 'use_system_malloc=yes\n' >> "$INST/conf/cubrid.conf"
  export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
fi
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =$((BP + 90))
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%P731]
SERVICE                 =ON
BROKER_PORT             =$BP
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =8
APPL_SERVER_SHM_ID      =$((BP + 91))
LOG_DIR                 =$OUT/sql_log
ERROR_LOG_DIR           =$OUT/error_log
APPL_SERVER_MAX_SIZE_HARD_LIMIT =4G
SQL_LOG                 =OFF
EOC
if [ ! -f "$OUT/db/databases.txt" ]; then
  (cd "$OUT/db" && cubrid createdb --db-volume-size=128M --log-volume-size=64M "$DB" en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
  csql -S -u dba -c "create table t731 (id int primary key); insert into t731 select rownum from db_class a, db_class b limit 2000; create table v731 (id int);" "$DB" > "$OUT/schema.out" 2>&1 || { echo "ABORT: schema"; exit 2; }
fi
javac -d "$OUT/java" $WS/tools/fold-v2/harness/r731/P731.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
spid() { pgrep -u "$USER" -f "cub_server $DB\$" | head -1; }
start_all() {
  ( [ -n "${STACK_KB:-}" ] && ulimit -s "$STACK_KB"; "$CTL" start "$DB" > "$OUT/start.out" 2>&1 )
  grep -q '^RESULT: OK' "$OUT/start.out" || return 1
  cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; sleep 2
}
echo "TAG $TAG kind $KIND port $PORT broker $BP stack ${STACK_KB:-$(ulimit -s)} memcheck ${MEMCHECK:-0} fingerprint $(sha256sum $INST/lib/libcubrid.so.11.5 | cut -c1-12)"
for N in "$@"; do
  [ -n "$(spid)" ] || { cubrid broker stop > /dev/null 2>&1 < /dev/null; start_all || { echo "ABORT: start"; exit 2; }; }
  P0=$(spid); T0=$(date +%s)
  case $KIND in
    in) python3 -I -c "import sys; n=int(sys.argv[1]); print('select count(*) from t731 where id in (' + ','.join(map(str, range(n))) + ')')" "$N" > "$OUT/stmt.sql" ;;
    values) python3 -I -c "import sys; n=int(sys.argv[1]); print('insert into v731 values ' + ','.join('(%d)' % i for i in range(n)))" "$N" > "$OUT/stmt.sql" ;;
    cols) python3 -I -c "import sys; n=int(sys.argv[1]); print('select ' + ','.join(map(str, range(n))))" "$N" > "$OUT/stmt.sql" ;;
    union) python3 -I -c "import sys; n=int(sys.argv[1]); print(' union all '.join('select %d' % i for i in range(n)))" "$N" > "$OUT/stmt.sql" ;;
    *) echo "ABORT: kind $KIND"; exit 2 ;;
  esac
  java -Xss64m -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" P731 127.0.0.1 $BP $DB dba "$OUT/stmt.sql" > "$OUT/client-$N.out" 2>&1
  sleep 1; P1=$(spid)
  CORES=$(find /data/core -maxdepth 1 -newermt "@$T0" -name 'core.*' 2>/dev/null | while read -r f; do file "$f" | grep -q "execfn: '$INST" && echo "$(basename "$f")"; done | tr '\n' ' ')
  echo "N $N $(grep -h '^STEP' "$OUT/client-$N.out" | cut -c1-160 | tr '\n' ' ') server $([ -n "$P0" ] && [ "$P0" = "$P1" ] && echo same || echo "GONE($P0->$P1)") cores [${CORES}]"
done
[ "$KIND" = values ] && csql -u dba -c "select count(*) from v731" "$DB" 2>&1 | grep -E '^ +[0-9]+' | sed 's/^/v731 rows /'
