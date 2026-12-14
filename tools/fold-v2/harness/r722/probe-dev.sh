#!/bin/bash
# probe-dev.sh <install> <tag>: probe_handle_bound.py against a CAS broker (STATEMENT_POOLING=OFF) of a copy of an
# install (develop: a cp -a of the develop 7ccb5bc867 optdebug install; FOLD=1 = a fold install, DIRECT_HANDOFF=ON broker),
# on the r722 port claim (1700 / 20000-20099).
# The database is created by that install in scratch fold-v2/r722/db-<tag>.
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2/r722; H=$WS/tools/fold-v2/harness/r722
I=${1:?install}; T=${2:?tag}; D=$S/db-$T; O=$S/probe-$T; mkdir -p $O
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
export CUBRID=$I CUBRID_DATABASES=$D PATH=$I/bin:$PATH LD_LIBRARY_PATH=$I/lib:$I/cci/lib
[ "$(command -v cubrid)" = "$I/bin/cubrid" ] || { echo "ABORT: cubrid is $(command -v cubrid)"; exit 2; }
(cd $WS && CONF=$WS/.git_ignored_dir/conf/r722.conf just conf > $O/conf.out 2>&1) || { echo "ABORT: conf"; exit 2; }
echo "stored_procedure=no" >> $I/conf/cubrid.conf
{ echo "[broker]"; echo "MASTER_SHM_ID=20090"; echo "ADMIN_LOG_FILE=log/broker/cubrid_broker.log"
  echo "[%r722]"; echo "SERVICE=ON"; echo "SSL=OFF"; echo "BROKER_PORT=20001"; echo "MIN_NUM_APPL_SERVER=1"; echo "MAX_NUM_APPL_SERVER=1"
  echo "APPL_SERVER_SHM_ID=20091"; echo "LOG_DIR=log/broker/sql_log"; echo "ERROR_LOG_DIR=log/broker/error_log"; echo "SQL_LOG=ON"
  echo "STATEMENT_POOLING=OFF"; echo "KEEP_CONNECTION=AUTO"; echo "CCI_DEFAULT_AUTOCOMMIT=OFF"; [ "${FOLD:-0}" = 1 ] && echo "DIRECT_HANDOFF=ON"; } > $I/conf/cubrid_broker.conf
if [ ! -e $D/r722 ]; then
  mkdir -p $D/r722 && (cd $D/r722 && cubrid createdb --db-volume-size=128M --log-volume-size=64M r722 en_US.utf8 < /dev/null > $O/createdb.out 2>&1) || { echo "ABORT: createdb"; tail -3 $O/createdb.out; exit 2; }
fi
$CTL start r722 > $O/start.out 2>&1 || { echo "ABORT: server start"; tail -3 $O/start.out; exit 2; }
cubrid broker start > $O/bstart.out 2>&1 < /dev/null
python3 -I $H/probe_handle_bound.py 20001 r722 > $O/probe.out 2>&1; echo "probe rc=$?"
python3 -I $H/probe_errcode.py 20001 r722 >> $O/probe.out 2>&1
if [ -n "${LEAK:-}" ]; then  # LEAK=<n>: server RSS over n connections of case B (control), then of case A
  SPID=$(ps -u $USER -o pid=,args= | awk '$2 ~ /cub_server$/ && $3 == "r722" {print $1}')
  for k in B A; do python3 -I $H/leak_handle.py 20001 r722 $SPID $k $LEAK 2>&1 | /usr/bin/grep '^OBS leak' >> $O/probe.out; done
fi
cubrid broker stop > $O/bstop.out 2>&1 < /dev/null; $CTL stop r722 > $O/stop.out 2>&1
cat $O/probe.out
