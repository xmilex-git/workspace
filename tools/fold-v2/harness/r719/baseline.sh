#!/bin/bash
# ws-719 CDC behavior probe: same script for develop and fold installs.
# usage: bash baseline.sh <install> <dbdir> <tag> [LIBFLAGS]
set -u
INST=$1; DBDIR=$2; TAG=$3; LIBFLAGS=${4:--lcubridcs}
WS=/home/cubrid/dev/workspace
S=$WS/.git_ignored_dir/scratch/ws719; H=$(cd "$(dirname "$0")" && pwd); mkdir -p $S  # outputs in S, sources in H
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=cdc719
PORT=1715
HOST=$(hostname -I | awk '{print $1}')
grep -q '^cubrid_port_id=1715$' $INST/conf/cubrid.conf && grep -q '^supplemental_log=1$' $INST/conf/cubrid.conf || { echo "conf of $INST is not ws719's (just conf)"; exit 1; }
export CUBRID=$INST PATH=$INST/bin:$PATH LD_LIBRARY_PATH=$INST/lib CUBRID_DATABASES=$DBDIR CUBRID_TMP=/home/cubrid/.w719tmp
mkdir -p $CUBRID_TMP $DBDIR
OUT=$S/probe-$TAG.log
: > $OUT
obs () { echo "OBS $*" >> $OUT; }

gcc -o $S/cdcprobe-$TAG $H/cdcprobe.c -I$INST/include -L$INST/lib $LIBFLAGS || { echo "compile failed"; exit 1; }
P=$S/cdcprobe-$TAG

bash $CTL stop $DB > $S/ctl-$TAG.log 2>&1
[ -e $DBDIR/$DB ] && { echo "remove $DBDIR/$DB first"; exit 1; }; mkdir -p $DBDIR/$DB
(cd $DBDIR/$DB && cubrid createdb -r $DB en_US.utf8 --db-volume-size=64M --log-volume-size=64M > $S/createdb-$TAG.log 2>&1)
bash $CTL start $DB >> $S/ctl-$TAG.log 2>&1 || { echo "start failed"; exit 1; }

q () { csql -u dba $DB -c "$1" >> $S/csql-$TAG.log 2>&1; }
q "create user u1 password 'u1pw'"
q "create user u2"
q "create user d1 password 'd1pw' groups dba"
q "create user d2 groups dba"
q "create table t (a int primary key, b varchar(20), c double)"

# login cases
TAG=ok        $P login $HOST $PORT $DB dba ""      >> $OUT 2>&1
TAG=dbagrp-nopw $P login $HOST $PORT $DB d2 ""     >> $OUT 2>&1
TAG=dbagrp-pw $P login $HOST $PORT $DB d1 d1pw     >> $OUT 2>&1
TAG=dbagrp-wrongpw $P login $HOST $PORT $DB d1 nope >> $OUT 2>&1
TAG=wrongpw   $P login $HOST $PORT $DB dba nope    >> $OUT 2>&1
TAG=nondba-pw $P login $HOST $PORT $DB u1 u1pw     >> $OUT 2>&1
TAG=nondba-nopw $P login $HOST $PORT $DB u2 ""     >> $OUT 2>&1
TAG=nouser    $P login $HOST $PORT $DB zz zz       >> $OUT 2>&1
TAG=baddb     $P login $HOST $PORT nosuchdb dba "" >> $OUT 2>&1
TAG=badport   $P login $HOST 1 $DB dba ""       >> $OUT 2>&1
TAG=localhost $P login localhost $PORT $DB dba "" >> $OUT 2>&1

# extraction: DML/DDL after t0
q "create table m0 (x int)"
sleep 2; T0=$(date +%s); sleep 2
q "insert into t values (1, 'x', 1.5)"
q "insert into t values (2, 'yy', 2.5)"
q "update t set b = 'zzz' where a = 1"
q "delete from t where a = 2"
q "create table t2 (k int)"
q "alter table t2 add column v varchar(5)"
csql -u u1 -p u1pw $DB -c "create table u1t (q int)" >> $S/csql-$TAG.log 2>&1
q "drop table t2"
sleep 2
TAG=extract EXTRACTION_TIMEOUT=5 $P extract $HOST $PORT $DB dba "" $T0 >> $OUT 2>&1

# takeover: A holds 8 s, B connects at 3 s
(TAG=holdA EXTRACTION_TIMEOUT=3 $P hold $HOST $PORT $DB dba "" 8 >> $OUT 2>&1) &
A=$!
sleep 3
TAG=takeB EXTRACTION_TIMEOUT=3 $P hold $HOST $PORT $DB dba "" 1 >> $OUT 2>&1
wait $A

# kill -9 of a parked consumer, then a new one
TAG=parked $P park $HOST $PORT $DB dba "" > $S/park-$TAG.out 2>&1 &
K=$!
for i in $(seq 1 30); do grep -q PARKED $S/park-$TAG.out && break; sleep 1; done
grep '^OBS' $S/park-$TAG.out >> $OUT
kill -9 $K; wait $K 2>/dev/null
sleep 1
q "insert into t values (3, 'after', 3.5)"
TAG=afterkill EXTRACTION_TIMEOUT=5 $P extract $HOST $PORT $DB dba "" $T0 >> $OUT 2>&1

# supplemental_log off -> -34
bash $CTL stop $DB >> $S/ctl-$TAG.log 2>&1
sed -i 's/^supplemental_log=1/supplemental_log=0/' $INST/conf/cubrid.conf
bash $CTL start $DB >> $S/ctl-$TAG.log 2>&1
TAG=nosupp $P login $HOST $PORT $DB dba "" >> $OUT 2>&1
bash $CTL stop $DB >> $S/ctl-$TAG.log 2>&1
sed -i 's/^supplemental_log=0/supplemental_log=1/' $INST/conf/cubrid.conf

/usr/bin/grep -c '^OBS' $OUT
ls $DBDIR/$DB/core* $INST/core* 2>/dev/null | head
