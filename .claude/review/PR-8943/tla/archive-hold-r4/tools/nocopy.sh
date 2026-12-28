#!/bin/bash
# -1436 with force_remove_log_archives=no and no log copier connected (the HA case of a stopped copylogdb):
# logpb_remove_archive_logs_exceed_limit returns at min_copied_pageid == NULL_PAGEID. CI debug build of the head.
set -u
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8943/tla-runs
WS=/home/cubrid/dev/workspace
export CUBRID=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8943/runtime/head/CUBRID
export PATH=$CUBRID/bin:$PATH
export CUBRID_DATABASES=$S/db
export CUBRID_TMP=$S/t
export LD_LIBRARY_PATH=$CUBRID/lib:${LD_LIBRARY_PATH:-}
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=r8943tla
R=$S/run3-nocopy
mkdir -p $R $S/t $S/db
cd $R
[ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "wrong cubrid"; exit 1; }
(cd $WS && CONF=$S/conf3/nocopy.conf CUBRID=$CUBRID just conf > $R/conf.log 2>&1) || { echo "just conf failed"; exit 1; }
mkdir -p $CUBRID_DATABASES/$DB
: > $CUBRID_DATABASES/databases.txt
(cd $CUBRID_DATABASES/$DB && cubrid createdb --db-volume-size=64M --log-volume-size=20M $DB en_US.utf8 > $R/createdb.log 2>&1) || { echo createdb failed; exit 1; }
bash $CTL start $DB > $R/start.log 2>&1
csql -udba $DB -c "create table t (id int primary key, c varchar(2000)); insert into t select rownum, repeat('a', 1000) from db_class a, db_class b limit 1000;" > setup.log 2>&1
md5s="md5(random())"
for i in `seq 1 15`; do md5s="$md5s||md5(random())"; done
for i in `seq 1 8`; do echo "update t set c = $md5s;"; done > load.sql
ERR=$CUBRID/log/server/${DB}_latest.err
cnt() { n=$(grep -c "CODE = $1," $ERR 2>/dev/null); echo ${n:-0}; }
narv() { ls $CUBRID_DATABASES/$DB/${DB}_lgar[0-9]* 2> /dev/null | wc -l; }
for r in `seq 1 8`; do csql -udba $DB -i load.sql > /dev/null 2>&1; echo ";checkpoint" | csql -udba --sysadm $DB > /dev/null 2>&1; echo "round $r: archives=`narv` -614=`cnt -614` -1436=`cnt -1436`"; done
csql -udba $DB -c "show log header" 2>&1 | grep -i -E "nxarv|last_deleted|syscrash" | head -4
grep -i "force_remove\|log_archive_max_total\|log_max_archives" $CUBRID/conf/cubrid.conf
bash $CTL stop $DB > $R/stop.log 2>&1
tail -2 $R/stop.log
cp $ERR $R/server.err 2>/dev/null
cubrid deletedb $DB > /dev/null 2>&1
rmdir $CUBRID_DATABASES/$DB 2>/dev/null
: > $CUBRID_DATABASES/databases.txt
