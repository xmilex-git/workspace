#!/bin/bash
# usage: bash scen3.sh <name: rd|wr|work|sess|slot|slot1>   (PR 8943 r3, instrumented fd4e24aed7, port 1700)
#   rd, wr, work: the r2 runs (scen2.sh) with log_archive_max_total_size
#   sess:  two loaddb sessions; the purger waits SESS ms before the session lookup, while the session it aborted
#          frees its worker index and the other session's worker takes it
#   slot:  a session that only wrote a SAVEPOINT (older first log record) and a write session are aborted by one
#          purger call; the write session's rollback ends last; no scheduled checkpoint (checkpoint_interval=60min)
#   slot1: the write session alone, same conf (control)
set -u
NAME=$1
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8943/tla-runs
WS=/home/cubrid/dev/workspace
export CUBRID=/home/cubrid/optdebug/CUBRID-PR8943-tla3
export PATH=$CUBRID/bin:$PATH
export CUBRID_DATABASES=$S/db
export CUBRID_TMP=$S/t
export LD_LIBRARY_PATH=$CUBRID/lib:${LD_LIBRARY_PATH:-}
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=r8943tla
R=$S/run3-$NAME${RUN_SUFFIX:-}
rm -f $S/arm/*
mkdir -p $R $S/arm $S/t $S/db
cd $R
TRACE=$R/trace.raw
: > $TRACE
[ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "wrong cubrid"; exit 1; }
CONFF=$S/conf3/main.conf
case $NAME in work|sess) CONFF=$S/conf3/worker.conf ;; slot|slot1) CONFF=$S/conf3/slot.conf ;; esac
(cd $WS && CONF=$CONFF CUBRID=$CUBRID just conf > $R/conf.log 2>&1) || { echo "just conf failed"; exit 1; }
mkdir -p $CUBRID_DATABASES/$DB $R/oldlogs
mv $CUBRID/log/server/${DB}_* $R/oldlogs/ 2>/dev/null
: > $CUBRID_DATABASES/databases.txt
(cd $CUBRID_DATABASES/$DB && cubrid createdb --db-volume-size=64M --log-volume-size=20M $DB en_US.utf8 > $R/createdb.log 2>&1) || { echo createdb failed; exit 1; }
CUBRID_TLA_TRACE_FILE=$TRACE CUBRID_TLA_ARM_DIR=$S/arm bash $CTL start $DB > $R/start.log 2>&1
tail -3 $R/start.log
csql -udba $DB > setup.log 2>&1 <<'SQL'
create user u_open;
create user u_late;
create user u_new;
create user u_x;
create table t (id int primary key, c varchar(2000));
insert into t select rownum, repeat('a', 1000) from db_class a, db_class b limit 1000;
create table t2 (id int);
create table t4 (id int primary key, c varchar(100));
create table t5 (id int primary key, c varchar(100));
grant select on t to u_open;
grant select on t to u_late;
grant select on t to u_new;
grant select on t to u_x;
grant select, insert on t2 to u_open;
grant select, insert on t4 to u_open;
SQL
md5s="md5(random())"
for i in `seq 1 15`; do md5s="$md5s||md5(random())"; done
for i in `seq 1 8`; do echo "update t set c = $md5s;"; done > load.sql
ERR=$CUBRID/log/server/${DB}_latest.err
load_only() { csql -udba $DB -i load.sql > /dev/null 2>&1; }
load_round() { load_only; echo ";checkpoint" | csql -udba --sysadm $DB > /dev/null 2>&1; }
cnt() { n=$(grep -c "CODE = $1," $ERR 2>/dev/null); echo ${n:-0}; }
is_open() { cubrid tranlist $DB 2> /dev/null | grep -q " $1 "; }
wait_open() { for i in `seq 1 100`; do is_open $1 && return; sleep 0.2; done; }
narv() { ls $CUBRID_DATABASES/$DB/${DB}_lgar[0-9]* 2> /dev/null | wc -l; }
open_fifo() { mkfifo $1.fifo; csql -u $2 --no-auto-commit $DB < $1.fifo > $1.out 2>&1 & echo $! > $1.pid; eval "exec $3> $1.fifo"; }

case $NAME in
wr)
  open_fifo late u_late 7; wait_open U_LATE
  open_fifo open u_open 8; wait_open U_OPEN
  echo "insert into dba.t2 values (1);" >&8; sleep 1
  echo "select count(*) from dba.t;" >&7; sleep 1
  for r in `seq 1 40`; do [ `cnt -1435` -ge 2 ] && break; load_round; done
  ;;
rd)
  open_fifo open u_open 8; wait_open U_OPEN
  echo "select count(*) from dba.t;" >&8; sleep 1
  for r in `seq 1 40`; do [ `cnt -1435` -ge 1 ] && break; load_round; done
  for r in `seq 1 3`; do load_round; done
  ;;
work)
  # hornetmj 4808778409: loaddb -C -c 1000000 of 400000 rows; 3 s later another session inserts key 399000
  # uncommitted, so the load waits; a third session makes archives
  ( echo "%class t4 (id c)"; seq 1 400000 | awk '{printf "%d '"'"'r%d'"'"'\n", $1, $1}' ) > t4.unl
  cubrid loaddb -C -u dba -c 1000000 -d t4.unl $DB > loaddb.out 2>&1 &
  echo $! > loaddb.pid
  sleep 3
  open_fifo x u_open 8; wait_open U_OPEN
  echo "insert into dba.t4 values (399000, 'x');" >&8; sleep 1
  for r in `seq 1 40`; do [ `cnt -1435` -ge 1 ] && break; load_round; done
  echo "rollback;" >&8; sleep 1
  for i in `seq 1 120`; do kill -0 `cat loaddb.pid` 2>/dev/null || break; sleep 1; done
  tail -3 loaddb.out
  ;;
sess)
  # load A (one batch of 400000 rows) waits on key 399000 of U_OPEN and keeps the archives; load B (batches of
  # 200 rows of 3000000) runs beside it. The purger aborts A's worker and, since no connection is at the worker's
  # index, waits SESS ms before the session lookup. In the window U_OPEN rolls back: A's worker ends and frees its
  # index, and a worker of B takes the lowest free index.
  ( echo "%class t4 (id c)"; seq 1 400000 | awk '{printf "%d '"'"'r%d'"'"'\n", $1, $1}' ) > t4.unl
  ( echo "%class t5 (id c)"; seq 1 3000000 | awk '{printf "%d '"'"'s%d'"'"'\n", $1, $1}' ) > t5.unl
  cubrid loaddb -C -u dba -c 1000000 -d t4.unl $DB > loaddbA.out 2>&1 &
  echo $! > loaddbA.pid
  sleep 3
  open_fifo x u_open 8; wait_open U_OPEN
  echo "insert into dba.t4 values (399000, 'x');" >&8; sleep 1
  cubrid tranlist $DB > tranlist0.txt 2>&1
  echo 60000 > $S/arm/SESS
  cubrid loaddb -C -u dba -c 200 -d t5.unl $DB > loaddbB.out 2>&1 &
  echo $! > loaddbB.pid
  for r in `seq 1 40`; do grep -q "a=Delay n=SESS" $TRACE && break; load_round; done
  grep -q "a=Delay n=SESS" $TRACE && echo "purger in SESS delay" || echo "no SESS delay seen"
  rm -f $S/arm/SESS
  cubrid tranlist $DB > tranlist1.txt 2>&1
  echo "rollback;" >&8
  for i in `seq 1 75`; do grep -q "a=R5s" $TRACE && break; sleep 1; done
  grep "a=R5s" $TRACE | head -2
  cubrid tranlist $DB > tranlist2.txt 2>&1
  for i in `seq 1 240`; do kill -0 `cat loaddbA.pid` 2>/dev/null || kill -0 `cat loaddbB.pid` 2>/dev/null || break; sleep 1; done
  echo "== A"; tail -4 loaddbA.out; echo "== B"; tail -4 loaddbB.out
  ;;
slot|slot1)
  # X (slot only) writes a SAVEPOINT record first; W inserts 200000 rows uncommitted; then the load. Vacuum stops
  # at W's MVCCID (snapshot job: W) and X's first record is the oldest (undo job: X): both are aborted in one call.
  # The load goes on without a checkpoint of its own while W rolls back, and after.
  if [ $NAME = slot ]; then
    open_fifo x u_x 9; wait_open U_X
    echo "savepoint sp1;" >&9; sleep 1
  fi
  open_fifo open u_open 8; wait_open U_OPEN
  echo "insert into dba.t2 select rownum from db_class a, db_class b, db_class c, db_class d limit ${W_ROWS:-200000};" >&8
  for i in `seq 1 600`; do grep -q "row" open.out && break; sleep 1; done; sleep 1
  cubrid tranlist $DB > tranlist0.txt 2>&1
  for r in `seq 1 40`; do [ `cnt -1435` -ge 1 ] && break; load_only; done
  echo "after first -1435: archives=`narv` -1435=`cnt -1435`"
  for r in `seq 1 8`; do load_only; echo "round $r: archives=`narv` -1435=`cnt -1435` -1436=`cnt -1436` open=`cubrid tranlist $DB 2>/dev/null | grep -c -E ' U_(X|OPEN) '`"; done
  echo ";checkpoint" | csql -udba --sysadm $DB > /dev/null 2>&1
  for r in `seq 1 2`; do load_only; echo "after checkpoint round $r: archives=`narv`"; done
  ;;
esac
echo "archives=`narv` -1433=`cnt -1433` -1434=`cnt -1434` -1435=`cnt -1435` -1436=`cnt -1436`"
grep -A1 -E "CODE = -143[3456]," $ERR | grep -v -E "^--$" > notes.log
cubrid tranlist $DB > tranlist_end.txt 2>&1
exec 7>&- 8>&- 9>&- 2>/dev/null
for f in *.pid; do [ -f $f ] && kill `cat $f` 2>/dev/null; done
sleep 1
bash $CTL stop $DB > $R/stop.log 2>&1
tail -2 $R/stop.log
cp $ERR $R/server.err 2>/dev/null
cubrid deletedb $DB > /dev/null 2>&1
rmdir $CUBRID_DATABASES/$DB 2>/dev/null
: > $CUBRID_DATABASES/databases.txt
rm -f *.fifo t4.unl t5.unl
echo "trace events: `grep -c TLATRACE $TRACE`"
