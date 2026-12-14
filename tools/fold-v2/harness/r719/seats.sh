#!/bin/bash
# ws-719 seat probe: does a running CDC consumer count against max_clients?
# usage: bash seats.sh <install> <dbdir> <tag>   (DB cdc719 must exist in dbdir; the server is stopped on entry)
set -u
INST=$1; DBDIR=$2; TAG=$3; EXTRA=${4:-}
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/ws719; H=$(cd "$(dirname "$0")" && pwd); mkdir -p $S  # outputs in S, sources in H
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=cdc719; PORT=1715
HOST=$(hostname -I | awk '{print $1}')
grep -q '^cubrid_port_id=1715$' $INST/conf/cubrid.conf && grep -q '^supplemental_log=1$' $INST/conf/cubrid.conf || { echo "conf of $INST is not ws719's (just conf)"; exit 1; }
export CUBRID=$INST PATH=$INST/bin:$PATH LD_LIBRARY_PATH=$INST/lib CUBRID_DATABASES=$DBDIR CUBRID_TMP=/home/cubrid/.w719tmp
OUT=$S/seats-$TAG.log
: > $OUT
P=$S/cdcprobe-$TAG
obs () { echo "OBS $*" >> $OUT; }

sed -i 's/^max_clients=.*/max_clients=10/' $INST/conf/cubrid.conf
[ -n "$EXTRA" ] && echo "$EXTRA" >> $INST/conf/cubrid.conf
bash $CTL start $DB > $S/ctl-seats-$TAG.log 2>&1

# a CDC consumer is parked; then ten csql sessions take the ten seats
TAG=park1 $P park $HOST $PORT $DB dba "" > $S/park1-$TAG.out 2>&1 &
K=$!
for i in $(seq 1 30); do grep -q PARKED $S/park1-$TAG.out && break; sleep 1; done
grep '^OBS' $S/park1-$TAG.out >> $OUT
PIDS=""
for i in $(seq 1 10); do
  csql -u dba $DB -c "select sleep(15) from db_root" > $S/sl$i-$TAG.out 2>&1 &
  PIDS="$PIDS $!"
done
sleep 6
csql -u dba $DB -c "select 1 from db_root" > $S/c11-$TAG.out 2>&1; obs "csql-11th rc=$?"
TAG=cdc-full $P login $HOST $PORT $DB dba "" >> $OUT 2>&1
n=0; for p in $PIDS; do wait $p && n=$((n+1)); done; obs "sleepers-ok=$n of 10"
kill -9 $K; wait $K 2>/dev/null
grep -h -i "error" $S/c11-$TAG.out | sed 's/^/ERRLINE /' >> $OUT
bash $CTL stop $DB >> $S/ctl-seats-$TAG.log 2>&1
sed -i 's/^max_clients=.*/max_clients=100/' $INST/conf/cubrid.conf
[ -n "$EXTRA" ] && sed -i "/^${EXTRA}$/d" $INST/conf/cubrid.conf
cat $OUT
