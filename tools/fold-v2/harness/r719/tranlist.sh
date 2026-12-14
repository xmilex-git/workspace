#!/bin/bash
# tranlist while a CDC consumer holds its session; usage: bash tranlist.sh <install> <dbdir> <tag>  (DB cdc719 exists)
set -u
INST=$1; DBDIR=$2; TAG=$3
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/ws719
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
grep -q '^cubrid_port_id=1715$' $INST/conf/cubrid.conf || { echo "conf"; exit 1; }
export CUBRID=$INST PATH=$INST/bin:$PATH LD_LIBRARY_PATH=$INST/lib CUBRID_DATABASES=$DBDIR CUBRID_TMP=/home/cubrid/.w719tmp
HOST=$(hostname -I | awk '{print $1}')
bash $CTL start cdc719 > $S/ctl-tranlist-$TAG.log 2>&1
(TAG=hold EXTRACTION_TIMEOUT=2 $S/cdcprobe-$TAG hold $HOST 1715 cdc719 dba "" 8 > $S/tranlist-probe-$TAG.log 2>&1) &
sleep 4
cubrid tranlist cdc719 2>&1 | sed 's/  */ /g'
wait
bash $CTL stop cdc719 >> $S/ctl-tranlist-$TAG.log 2>&1
cat $S/tranlist-probe-$TAG.log
