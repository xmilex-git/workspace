#!/bin/bash
# u2-perf-round.sh: one round of map ticket #668's timing on a perf node, run by perfsrv.sh exec (CUBRID,
# CUBRID_DATABASES and OUT are set; cwd is OUT). TAG names the install. The DB and the object file are made by
# the first round.
# Exception to unit_tests/fold (#739): release performance benchmark on perf-node0/1 (UNIT_TESTS builds cannot be timed).
set -u
export CUBRID_TMP="$OUT/tmp"
mkdir -p "$CUBRID_TMP"
DB=u2perf; D=$CUBRID_DATABASES/$DB; F=$OUT/obj-5m
if [ ! -f "$F" ]; then
  { echo '%class [pt] ([a] [b] [c])'; seq 1 5000000 | awk '{ printf "%d %d '"'"'row%dxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'"'"'\n", $1, $1 % 1000, $1 }'; } > "$F"
fi
if [ ! -d "$D" ]; then
  mkdir -p "$D" && (cd "$D" && cubrid createdb --db-volume-size=4G --log-volume-size=512M $DB en_US.utf8 > $OUT/createdb.out 2>&1) || { echo "ABORT createdb"; exit 2; }
  cubrid server start $DB > $OUT/start0.out 2>&1
  csql -u dba -c "CREATE TABLE pt (a INT, b INT, c VARCHAR(100))" $DB > $OUT/sql0.out 2>&1
  cubrid server stop $DB > $OUT/stop0.out 2>&1
fi
t() { local s=$(date +%s%N); "$@" > $OUT/cmd.out 2>&1; local rc=$?; echo "$TAG $LABEL rc=$rc $(( ($(date +%s%N) - s) / 1000000 )) ms"; }
cubrid server start $DB > $OUT/start.out 2>&1 || { echo "ABORT start"; tail -3 $OUT/start.out; exit 2; }
csql -u dba -c "TRUNCATE TABLE pt" $DB > $OUT/sql.out 2>&1
mkdir -p $OUT/ul $OUT/ul8 $OUT/ul0; rm -f $OUT/ul/* $OUT/ul8/* $OUT/ul0/*
LABEL="loaddb -C 5M rows" t cub_admin loaddb -C -u dba -d "$F" $DB
LABEL="unloaddb -C -d" t cub_admin unloaddb -C -O $OUT/ul -d $DB
LABEL="unloaddb -C -d --thread-count 8" t cub_admin unloaddb -C -O $OUT/ul8 --thread-count 8 -d $DB
LABEL="unloaddb -C -d --thread-count 0" t cub_admin unloaddb -C -O $OUT/ul0 --thread-count 0 -d $DB
echo "$TAG rows $(wc -l < $OUT/ul/${DB}_objects) $(wc -l < $OUT/ul8/${DB}_objects) $(wc -l < $OUT/ul0/${DB}_objects) sorted-sum $(LC_ALL=C sort $OUT/ul/${DB}_objects | md5sum | cut -c1-12) $(LC_ALL=C sort $OUT/ul8/${DB}_objects | md5sum | cut -c1-12) $(LC_ALL=C sort $OUT/ul0/${DB}_objects | md5sum | cut -c1-12)"
cubrid server stop $DB > $OUT/stop.out 2>&1
rm -f $OUT/${DB}_loaddb.log
