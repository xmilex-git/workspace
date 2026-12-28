#!/bin/bash
# mixed-format recovery and downgrade refusal (PR 8940 review); base = develop 9506a1b8e2 optdebug, head = aa3126f3ab optdebug (r7)
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
BASE=$WS/.git_ignored_dir/scratch/pr8940/runtime/base-debug/CUBRID
HEAD=$HOME/optdebug/CUBRID-PR8940-tla
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/mixed7c
[ -e $RUN ] && { echo "run dir exists: $RUN"; exit 1; }; mkdir -p $RUN/dbs $RUN/db $HOME/ctmp/c7b $HOME/ctmp/c7h; touch $RUN/dbs/databases.txt
DB=mx8940; ROWS=200
use () { if [ $1 = base ]; then I=$BASE; T=$HOME/ctmp/c7b; else I=$HEAD; T=$HOME/ctmp/c7h; fi
  if [ $1 = base ]; then unset CUBRID_TLA_MUTANT; else export CUBRID_TLA_MUTANT=compat_bump; fi; export CUBRID=$I PATH=$I/bin:/usr/bin:/bin CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$T LD_LIBRARY_PATH=$I/lib; }
val () { echo "substr(md5(k||'$2a')||md5(k||'$2b')||md5(k||'$2c')||md5(k||'$2d')||md5(k||'$2e'),1,$1)"; }
dump () { csql -u dba -c "select k, md5(f0||f1||f2||f3||f4||f5||f6||f7||f8||f9) from t order by k" $DB | grep -E "^ +[0-9]+ +'[0-9a-f]{32}'" > $1; }
vac () { $CTL stop $DB > /dev/null; cubrid vacuumdb -S $DB > /dev/null 2>&1; $CTL start $DB | grep RESULT; }
crash_mid () {  # committed update $1, uncommitted update $2 in flight, then kill -9
  csql -u dba -c "$1" $DB > /dev/null 2>&1; dump $RUN/expected.txt
  printf "$2;\nselect sleep (60);\n" | csql -u dba --no-auto-commit $DB > /dev/null 2>&1 &
  bg=$!
  for n in $(seq 1 60); do cubrid tranlist $DB 2>/dev/null | grep -q sleep && break; sleep 1; done
  pid=$(pgrep -u $(id -u) -xf "cub_server $DB"); kill -9 $pid; wait $bg 2>/dev/null
  for n in $(seq 1 30); do kill -0 $pid 2>/dev/null || break; sleep 1; done
  $CTL stop $DB | grep -E 'MASTER'; }
cmp_rows () { dump $RUN/after.txt; if cmp -s $RUN/expected.txt $RUN/after.txt && [ $(wc -l < $RUN/after.txt) -eq $ROWS ]; then echo "$1: rows SAME"; else echo "$1: rows DIFF $(diff $RUN/expected.txt $RUN/after.txt | grep -c '^[<>]')"; fi; }
use base
(cd $RUN/db && cubrid createdb -r $DB --db-volume-size=64M --log-volume-size=64M en_US > $RUN/createdb.log 2>&1) || exit 1
$CTL start $DB | grep RESULT
csql -u dba $DB > /dev/null 2>&1 <<SQL
create table t (k int primary key, f0 varchar(200), f1 varchar(200), f2 varchar(200), f3 varchar(200), f4 varchar(200),
                f5 varchar(200), f6 varchar(200), f7 varchar(200), f8 varchar(200), f9 varchar(200));
insert into t select k, $(val 100 i0), $(val 100 i1), $(val 100 i2), $(val 100 i3), $(val 100 i4),
         $(val 100 i5), $(val 100 i6), $(val 100 i7), $(val 100 i8), $(val 100 i9)
    from (select rownum k from db_class a, db_class b limit $ROWS) x;
SQL
vac
echo "1. base writes (log_diff only) and crashes"
crash_mid "update t set f3 = $(val 100 u1); update t set f2 = $(val 100 u1b)" "update t set f4 = $(val 100 u2)"
use head
echo "2. head (disk level 11.52) starts on the log base wrote"
$CTL start $DB | grep RESULT; ls -t $HEAD/log/server/${DB}_*.err 2>/dev/null | head -1 | xargs -r grep -hE -B1 'compatib|INCOMPATIBLE|is not compatible' | head -4
$CTL stop $DB | grep MASTER
use base
echo "3. base recovers its own log"
$CTL start $DB | grep RESULT; cmp_rows "base after head refused"
$CTL stop $DB | grep -E 'RESULT|MASTER'
echo "4. head (11.52) creates a database and runs on it"
use head
(cd $RUN/db && cubrid createdb -r mx2 --db-volume-size=64M --log-volume-size=64M en_US > $RUN/createdb2.log 2>&1) && echo "createdb mx2 ok"
$CTL start mx2 | grep RESULT; csql -u dba -c "create table z (a int); insert into z values (1); select count(*) from z" mx2 2>&1 | grep -E "^ +[0-9]+$"; $CTL stop mx2 | grep -E 'RESULT|MASTER'
echo "5. base on the 11.52 database"
use base; $CTL start mx2 | grep RESULT; $CTL stop mx2 | grep MASTER
