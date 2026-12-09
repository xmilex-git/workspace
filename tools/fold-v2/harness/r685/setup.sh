#!/bin/bash
# setup.sh <source install> <copy name> <cpus> <max_request_concurrency> <max_request_worker>
# copies the install, writes the probe conf, creates the db if missing, starts the server bound to <cpus>
set -u
SRC=$1; NAME=$2; CPUS=$3; MRC=$4; MRW=$5
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
case $NAME in /*) INST=$NAME; TAG=$(basename $(dirname $NAME))-$(basename $NAME);; *) INST=$R685/$NAME; TAG=$NAME; [ -d "$INST" ] || cp -a "$SRC" "$INST";; esac
. $R685/env.sh "$INST"
command -v cubrid
CONF=$R685/$TAG.conf
/usr/bin/grep -v -E '^(parallelism|max_parallel_workers|thread_worker_timeout_seconds|max_request_concurrency|max_request_worker)=' ${BASECONF:-$WS/.git_ignored_dir/conf/r685.conf} > $CONF
printf 'max_request_concurrency=%s\nmax_request_worker=%s\n' "$MRC" "$MRW" >> $CONF
[ -n "${EXTRA_CONF:-}" ] && printf '%s\n' "$EXTRA_CONF" >> $CONF
cp -f $CONF $INST/conf/cubrid.conf
if [ ! -f "$CUBRID_DATABASES/databases.txt" ] || ! /usr/bin/grep -q "^$DB" "$CUBRID_DATABASES/databases.txt"; then
  mkdir -p $CUBRID_DATABASES/$DB && (cd $CUBRID_DATABASES/$DB && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > $R685/$TAG.createdb.out 2>&1)
  csql -S -u dba $DB -c "create table t (id int primary key, v int); insert into t values (1,0),(2,0),(3,0);" >> $R685/$TAG.createdb.out 2>&1
fi
taskset -c "$CPUS" bash $CTL start $DB > $R685/$TAG.start.out 2>&1
/usr/bin/grep -E '^RESULT' $R685/$TAG.start.out
cubrid paramdump -C $DB 2>/dev/null | /usr/bin/grep -E 'max_request_(concurrency|worker)|max_clients'
