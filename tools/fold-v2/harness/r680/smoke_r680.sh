#!/bin/bash
# smoke_r680.sh <tag> <install>: the HA idle close (#680, ADR 0096) on a three-node HA cluster of the U3 harness.
# n1 active, n2 and n3 standby; every node runs a slave-only broker with KEEP_CONNECTION=AUTO (33012) and one with ON
# (33013), SQL_LOG=ON. The table whoami has no primary key, so HA does not replicate its rows: each node holds its own
# name. A JDBC and a CCI client (in n1's container) connect to n2's and n3's brokers, each with the other as altHost,
# read whoami, idle, and read again after n1's processes were killed and a standby became active: a server alive whose
# admission check now refuses the slave-only type.
#   with the change: every second read answers the node still standby, no error; the new active's SQL log has the
#   warning line for each of its idle sessions
#   before it (fork 3c1cdf1ace): the sessions on the new active stay there and read from it
# Not discriminating, for that reason left out: maintenance (the server ends the clients it does not allow itself).
# MEMCHECK=1: use_system_malloc=yes and MALLOC_CHECK_=3 MALLOC_PERTURB_=165 for the servers (cubrid-diagnose P19).
# KEEP=1 leaves the containers up. Output: OBS lines; RESULT line when EXPECT=1.
set -u
TAG="${1:?tag}"; INST="${2:?install}"
H=/home/cubrid/dev/workspace/tools/fold-v2/harness
D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/u3
export RUN_NAME="r680-$TAG" SUB="${SUB:-10.89.168}"
R=$D/runs/$RUN_NAME
EXTRA=""; ENVV=""
if [ "${MEMCHECK:-0}" = 1 ]; then EXTRA="use_system_malloc=yes"; ENVV="-e MALLOC_CHECK_=3 -e MALLOC_PERTURB_=165"; fi
n() { local k=$1; shift; podman exec $ENVV "u3_${TAG}_n$k" bash /probe/node.sh "$@"; }
obs() { echo "OBS $*"; }
cleanup() { [ "${KEEP:-0}" = 1 ] || bash $H/u3/ha/down.sh "$TAG" > /dev/null; }
trap cleanup EXIT
EXTRA_CONF="$EXTRA" bash $H/u3/ha/up.sh "$TAG" "$INST" 3 > /dev/null || { echo "ABORT: up"; exit 2; }
for k in 1 2 3; do
  { printf '[broker]\nMASTER_SHM_ID           =30001\nADMIN_LOG_FILE          =log/broker/cubrid_broker.log\n'
    for b in "R680SO 33012 AUTO 30011" "R680SON 33013 ON 30012"; do set -- $b
      printf '\n[%%%s]\nSERVICE                 =ON\nBROKER_PORT             =%s\nMIN_NUM_APPL_SERVER     =3\nMAX_NUM_APPL_SERVER     =3\nAPPL_SERVER_SHM_ID      =%s\nLOG_DIR                 =log/broker/sql_log\nERROR_LOG_DIR           =log/broker/error_log\nSQL_LOG                 =ON\nKEEP_CONNECTION         =%s\nACCESS_MODE             =SO\n' "$1" "$2" "$4" "$3"
    done; } > "$R/n$k/CUBRID/conf/cubrid_broker.conf"
done
ENVV="$ENVV" bash $H/u3/ha/start.sh "$TAG" 3 > "$R/start.out" 2>&1
for k in 1 2 3; do obs mode-n$k "$(n $k mode | tail -1)"; n $k run cubrid broker start > "$R/broker-n$k.out"; done
n 1 sql "create table whoami (n varchar(8)); insert into whoami values ('n1');" > "$R/sql-n1.out"
for k in 2 3; do
  for _ in $(seq 1 30); do n $k sql "select count(*) from db_class where class_name = 'whoami'" | /usr/bin/grep -q '^ *1$' && break; sleep 1; done
  n $k run csql --sysadm --write-on-standby -u dba hadb@localhost -c "insert into whoami values ('n$k')" > "$R/sql-n$k.out"
  obs n$k-insert "$(/usr/bin/grep -E 'affected|ERROR' "$R/sql-n$k.out" | head -1)"
done
mkdir -p "$R/n1/CUBRID/r680"; cp $H/r680/R680Jdbc.java $H/r680/r680cci.c "$R/n1/CUBRID/r680/"
n 1 run javac -cp /home/CUBRID/jdbc/cubrid_jdbc.jar -d /home/CUBRID/r680 /home/CUBRID/r680/R680Jdbc.java > "$R/javac.out"
n 1 run gcc -o /home/CUBRID/r680/r680cci /home/CUBRID/r680/r680cci.c -I/home/CUBRID/include -L/home/CUBRID/cci/lib \
  -L/home/CUBRID/lib -lcascci -Wl,-rpath,/home/CUBRID/cci/lib -Wl,-rpath,/home/CUBRID/lib > "$R/gcc.out"
GO=/home/CUBRID/r680/go
podman exec -d "u3_${TAG}_n1" bash /probe/node.sh bg jdbc java -cp /home/CUBRID/r680:/home/CUBRID/jdbc/cubrid_jdbc.jar \
  R680Jdbc $GO "jdbc:cubrid:hanode2:33012:hadb:::?altHosts=hanode3:33012" "jdbc:cubrid:hanode2:33013:hadb:::?altHosts=hanode3:33013" \
  "jdbc:cubrid:hanode3:33012:hadb:::?altHosts=hanode2:33012" "jdbc:cubrid:hanode3:33013:hadb:::?altHosts=hanode2:33013"
podman exec -d "u3_${TAG}_n1" bash /probe/node.sh bg cci /home/CUBRID/r680/r680cci $GO \
  "cci:CUBRID:hanode2:33012:hadb:::?altHosts=hanode3:33012" "cci:CUBRID:hanode2:33013:hadb:::?altHosts=hanode3:33013" \
  "cci:CUBRID:hanode3:33012:hadb:::?altHosts=hanode2:33012" "cci:CUBRID:hanode3:33013:hadb:::?altHosts=hanode2:33013"
P=$R/n1/CUBRID/log/probe
for _ in $(seq 1 60); do /usr/bin/grep -q '^idle' $P/bg_jdbc.out 2>/dev/null && /usr/bin/grep -q '^idle' $P/bg_cci.out 2>/dev/null && break; sleep 1; done
podman exec "u3_${TAG}_n1" sh -c 'kill -9 $(pgrep -x cub_master) $(pgrep -x cub_server) 2>/dev/null'
act=; for _ in $(seq 1 120); do
  for k in 2 3; do n $k mode | /usr/bin/grep -q 'is active' && act=$k; done
  [ -n "$act" ] && break; sleep 1
done
stb=$((5 - act)); obs new-active "n$act"; sleep 2
touch "$R/n1/CUBRID/r680/go"
for _ in $(seq 1 120); do n 1 bgdone jdbc && n 1 bgdone cci && break; sleep 1; done
sed 's/^/OBS jdbc /' $P/bg_jdbc.out; sed 's/^/OBS cci /' $P/bg_cci.out
warn=$(cat "$R"/n$act/CUBRID/log/broker/sql_log/*.log 2>/dev/null | /usr/bin/grep -c "HA state refuses this broker's type")
obs warn-lines-new-active "$warn"
cores=$(find "$R/cores" -type f | wc -l); obs cores "$cores"
if [ "${EXPECT:-0}" = 1 ]; then
  ok=1
  for f in jdbc cci; do
    [ "$(/usr/bin/grep -cE '^before [12] n2$|^before [34] n3$' $P/bg_$f.out)" = 4 ] || ok=0
    [ "$(/usr/bin/grep -c "^after [1234] n$stb\$" $P/bg_$f.out)" = 4 ] || ok=0
  done
  [ "$warn" -ge 4 ] || ok=0; [ "$cores" = 0 ] || ok=0
  [ $ok = 1 ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
fi
