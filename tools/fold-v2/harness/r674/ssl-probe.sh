#!/bin/bash
# ssl-probe.sh <install> <tag> [SSL_DB]: two databases (ssl_a, ssl_b) behind one cleartext and one SSL broker.
# Prints, per case, what a driver gets.  #674 (SSL to several databases): develop vs the fold, old JDBC (the install's
# jar) and the raw bytes of hdr.py: a header bit alone (C6, C7), a driver that names its database before TLS (N1-N4).
# SSL_DB fills DIRECT_HANDOFF_SSL_DB (fold); "-" leaves it out.  Needs the port claim ws674 (cubrid_port_id 1702, brokers 20201/20202, shm 20290-20292);
# restores the install's confs and certificate.  SESSCONF: the session conf (default ws674.conf; the memory check adds
# use_system_malloc=yes and runs with MALLOC_CHECK_=3 MALLOC_PERTURB_=165 in the environment).
set -u
INST=${1:?install}; TAG=${2:?tag}; SSLDB=${3:--}
WS=/home/cubrid/dev/workspace; HERE=$WS/tools/fold-v2/harness/r674
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws674/ssl-$TAG; mkdir -p "$OUT/java" "$OUT/db" "$OUT/bak"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
PORT=20201; SPORT=20202; JAR="$INST/jdbc/cubrid_jdbc.jar"
# OLDJAR: a driver that does not name its database (the develop install's); empty: the O rows are skipped
OLDJAR=${OLDJAR:-}
for f in cubrid.conf cubrid_broker.conf cas_ssl_cert.crt cas_ssl_cert.key; do [ -f "$INST/conf/$f" ] && cp -p "$INST/conf/$f" "$OUT/bak/"; done
cleanup() {
  cubrid broker stop > "$OUT/broker-stop.out" 2>&1 < /dev/null
  for d in ssl_a ssl_b; do "$CTL" stop $d > "$OUT/stop-$d.out" 2>&1; done
  cp -p "$OUT/bak/"* "$INST/conf/"
}
trap cleanup EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=r674" -keyout "$OUT/ssl.key" -out "$OUT/ssl.crt" > "$OUT/openssl.out" 2>&1 || { echo "ABORT: openssl"; exit 2; }
cp "$OUT/ssl.crt" "$INST/conf/cas_ssl_cert.crt"; cp "$OUT/ssl.key" "$INST/conf/cas_ssl_cert.key"; chmod 600 "$INST/conf/cas_ssl_cert.key"
(cd $WS && CONF=${SESSCONF:-$WS/.git_ignored_dir/conf/ws674.conf} CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
SSLLINE=""; [ "$SSLDB" != "-" ] && SSLLINE="DIRECT_HANDOFF_SSL_DB   =$SSLDB"
cat > "$INST/conf/cubrid_broker.conf" <<EOC
[broker]
MASTER_SHM_ID           =20290
ADMIN_LOG_FILE          =log/broker/cubrid_broker.log

[%R674]
SERVICE                 =ON
BROKER_PORT             =$PORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =20291
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log

[%R674S]
SERVICE                 =ON
BROKER_PORT             =$SPORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =4
APPL_SERVER_SHM_ID      =20292
LOG_DIR                 =log/broker/sql_log
ERROR_LOG_DIR           =log/broker/error_log
SSL                     =ON
$SSLLINE
EOC
for d in ssl_a ssl_b; do
  if ! /usr/bin/grep -qE "^$d[[:space:]]" "$OUT/db/databases.txt" 2>/dev/null; then
    mkdir -p "$OUT/db/$d"
    (cd "$OUT/db/$d" && cubrid createdb --db-volume-size=32M --log-volume-size=32M $d en_US.utf8 > "$OUT/createdb-$d.out" 2>&1) || { echo "ABORT: createdb $d"; exit 2; }
  fi
  "$CTL" start $d > "$OUT/start-$d.out" 2>&1; grep -q '^RESULT: OK' "$OUT/start-$d.out" || { echo "ABORT: start $d"; exit 2; }
done
javac -d "$OUT/java" $WS/tools/fold-v2/harness/b2/smoke/B2Jdbc.java > "$OUT/javac.out" 2>&1 || { echo "ABORT: javac"; exit 2; }
cubrid broker start > "$OUT/broker-start.out" 2>&1 < /dev/null; echo "broker start rc=$? : $(tr '\n' ' ' < "$OUT/broker-start.out" | cut -c1-200)"; sleep 2
echo "TAG $TAG $(cubrid_rel | grep -o '(11[^)]*)' | head -1) SSL_DB=$SSLDB"
j() { java -cp "$OUT/java:${JJAR:-$JAR}" B2Jdbc 127.0.0.1 "$1" "$2" dba "$3" "q:SELECT 674 FROM db_root" 2>&1 | grep -E 'B2: (q|CONNECT)' | tr '\n' ' '; echo; }
echo "C1 JDBC ssl       -> ssl_a : $(j $SPORT ssl_a ssl)"
echo "C2 JDBC ssl       -> ssl_b : $(j $SPORT ssl_b ssl)"
echo "C3 JDBC ssl       -> nodb  : $(j $SPORT nodb ssl)"
echo "C4 JDBC plain     -> nodb  : $(j $PORT nodb -)"
if [ -n "$OLDJAR" ]; then
  echo "O1 old JDBC ssl   -> ssl_a : $(JJAR=$OLDJAR j $SPORT ssl_a ssl)"
  echo "O2 old JDBC ssl   -> ssl_b : $(JJAR=$OLDJAR j $SPORT ssl_b ssl)"
fi
h() { timeout 40 python3 -I "$HERE/hdr.py" 127.0.0.1 $SPORT "$1" "$2" 2>&1 | tr '\n' ' '; echo; }
echo "C5 raw JDBC header        -> ssl_b : $(h ssl_b old)"
echo "C6 raw +bit 0x08 byte 7   -> ssl_b : $(h ssl_b bit7)"
echo "C7 raw +bit 0x01 byte 9   -> ssl_b : $(h ssl_b bit9)"
echo "N1 names its db           -> ssl_a : $(h ssl_a name)"
echo "N2 names its db           -> ssl_b : $(h ssl_b name)"
echo "N3 names its db           -> nodb  : $(h nodb name)"
echo "N4 names its db, health check      : $(h ___health_check_dummy_db___ name)"
echo "N5 old header, health check        : $(h ___health_check_dummy_db___ old)"
echo "P1 JDBC plain     -> ssl_b : $(j $PORT ssl_b -)"
