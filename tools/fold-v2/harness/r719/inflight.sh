#!/bin/bash
# A waits in an extraction (no changes, extraction timeout 8 s) while B starts: A's reply finds it lost CDC.
# usage: bash inflight.sh <install> <dbdir> <tag>   (DB cdc719 exists in dbdir, server stopped)
set -u
INST=$1; DBDIR=$2; TAG=$3
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/ws719; H=$(cd "$(dirname "$0")" && pwd); mkdir -p $S  # outputs in S, sources in H
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
grep -q '^cubrid_port_id=1715$' $INST/conf/cubrid.conf || { echo "conf"; exit 1; }
export CUBRID=$INST PATH=$INST/bin:$PATH LD_LIBRARY_PATH=$INST/lib CUBRID_DATABASES=$DBDIR CUBRID_TMP=/home/cubrid/.w719tmp
HOST=$(hostname -I | awk '{print $1}')
OUT=$S/inflight-$TAG.log; : > $OUT
bash $CTL start cdc719 > $S/ctl-inflight-$TAG.log 2>&1
(TAG=waitA EXTRACTION_TIMEOUT=8 $S/cdcprobe-$TAG extract $HOST 1715 cdc719 dba "" $(date +%s) >> $OUT 2>&1) &
A=$!
sleep 3
TAG=startB EXTRACTION_TIMEOUT=3 $S/cdcprobe-$TAG hold $HOST 1715 cdc719 dba "" 0 >> $OUT 2>&1
wait $A
bash $CTL stop cdc719 >> $S/ctl-inflight-$TAG.log 2>&1
cat $OUT
