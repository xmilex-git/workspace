#!/usr/bin/env bash
# remote.sh <up|down> <install> <tag>  — a remote CUBRID (server + broker) for the DBLINK smoke of #681.
# Runs a shared install without touching its conf: every path comes from the environment.
set -u
act="$1"; inst="$2"; tag="$3"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-681
D="$S/r-$tag"
PORT="${R_PORT:-1703}"; BPORT="${R_BPORT:-36310}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/t$tag" CUBRID_CONF_FILE="$D/cubrid.conf" CUBRID_BROKER_CONF_FILE="$D/broker.conf"
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
export CUBRID_SERVER_CTL_LOGDIR="$D/ctl"

if [ "$act" = up ]; then
  mkdir -p "$D/db/rdb" "$CUBRID_TMP" "$D/blog" "$D/ctl"
  printf '[common]\ndata_buffer_size=512M\nmax_clients=50\ncubrid_port_id=%s\n' "$PORT" > "$D/cubrid.conf"
  cat > "$D/broker.conf" <<EOF
[broker]
MASTER_SHM_ID           =$((BPORT + 1))
ADMIN_LOG_FILE          =$D/blog/cubrid_broker.log
[%r681]
SERVICE                 =ON
BROKER_PORT             =$BPORT
MIN_NUM_APPL_SERVER     =2
MAX_NUM_APPL_SERVER     =5
APPL_SERVER_SHM_ID      =$BPORT
LOG_DIR                 =$D/blog/sql_log
ERROR_LOG_DIR           =$D/blog/error_log
SQL_LOG                 =ON
KEEP_CONNECTION         =AUTO
CCI_DEFAULT_AUTOCOMMIT  =ON
EOF
  if [ ! -f "$D/db/databases.txt" ]; then
    ( cd "$D/db/rdb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M rdb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "createdb FAILED"; tail -5 "$D/createdb.log"; exit 1; }
    csql -S -u dba rdb -c "create table rt (a int, b varchar(20)); insert into rt values (1, 'remote-$tag');" >> "$D/createdb.log" 2>&1
  fi
  "$CTL" start rdb | tail -2
  cubrid broker start < /dev/null > "$D/broker-start.log" 2>&1; echo "broker start rc=$?"
  cubrid_rel | tail -1
  ss -ltn | /usr/bin/grep -E ":($PORT|$BPORT) "
else
  cubrid broker stop < /dev/null > "$D/broker-stop.log" 2>&1; echo "broker stop rc=$?"
  "$CTL" stop rdb | tail -2
fi
