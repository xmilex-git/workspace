#!/bin/bash
# usage: bash trace_mid.sh <install> <label> [mutant]  -- trace_run.sh with updates whose split takes a middle (PR 8940 r4: the first update cuts f9 by the 8 bytes the header grows by and keeps the record length, so log_diff; the window update and the f8/f2 update take a middle with records of other lengths)
INST=$1; LABEL=$2; MUT=${3:-}
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/tr-$LABEL
[ -e $RUN ] && { echo "run dir exists: $RUN"; exit 1; }; mkdir -p $RUN/dbs $RUN/db $HOME/ctmp/tr$LABEL; touch $RUN/dbs/databases.txt
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/tr$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid"; exit 1; }
DB=tr$LABEL; ROWS=5; TR=$RUN/trace.log; : > $TR
srv () { CUBRID_TLA_TRACE=$TR CUBRID_TLA_MUTANT=$MUT $CTL $1 $DB | grep -E 'RESULT'; }
val () { echo "substr(md5(k||'$2a')||md5(k||'$2b')||md5(k||'$2c')||md5(k||'$2d')||md5(k||'$2e'),1,$1)"; }
q () { csql -u dba $DB > /dev/null 2>&1; }
dump () { csql -u dba -c "select k, md5(f0||f1||f2||f3||f4||f5||f6||f7||f8||f9) from t order by k" $DB | grep -E "^ +[0-9]+ +'[0-9a-f]{32}'" > $1; }
vac () { $CTL stop $DB > /dev/null; cubrid vacuumdb -S $DB > /dev/null 2>&1; srv start; }
(cd $RUN/db && cubrid createdb -r $DB --db-volume-size=64M --log-volume-size=64M en_US > $RUN/createdb.log 2>&1) || exit 1
srv start
q <<SQL
create table t (k int primary key, f0 varchar(200), f1 varchar(200), f2 varchar(200), f3 varchar(200), f4 varchar(200),
                f5 varchar(200), f6 varchar(200), f7 varchar(200), f8 varchar(200), f9 varchar(200));
insert into t select k, $(val 100 i0), $(val 100 i1), $(val 100 i2), $(val 100 i3), $(val 100 i4),
         $(val 100 i5), $(val 100 i6), $(val 100 i7), $(val 100 i8), $(val 100 i9)
    from (select rownum k from db_class a, db_class b limit $ROWS) x;
SQL
q <<SQL
update t set f9 = substr(f9, 1, 92), f3 = $(val 100 u1);
update t set f4 = $(val 100 u2);
SQL
vac
start_time=$(date +%d-%m-%Y:%H:%M:%S); sleep 2
q <<SQL
update t set f3 = $(val 100 u3);
SQL
vac
q <<SQL
update t set f9 = substr(f9, 1, 76), f5 = $(val 110 m5);
SQL
sleep 2; end_time=$(date +%d-%m-%Y:%H:%M:%S)
echo "" | cubrid flashback $DB -s $start_time -e $end_time dba.t > $RUN/fb_summary.txt 2>&1
for tid in $(awk '$1 ~ /^[0-9]+$/ && $2 == "DBA" { print $1 }' $RUN/fb_summary.txt); do
  echo "$tid" | cubrid flashback $DB -s $start_time -e $end_time dba.t >> $RUN/fb_statements.txt 2>&1
done
echo "flashback updates: $(grep -c '^update ' $RUN/fb_statements.txt 2>/dev/null)"
vac
q <<SQL
update t set f8 = substr(f8, 1, 84), f2 = $(val 108 m2);
update t set f5 = $(val 100 u5);
update t set f6 = $(val 150 u6);
SQL
dump $RUN/expected.txt
printf "update t set f7 = $(val 100 u7);\nupdate t set f8 = $(val 50 u8);\nselect sleep (60);\n" | csql -u dba --no-auto-commit $DB > /dev/null 2>&1 &
bg=$!
for n in $(seq 1 60); do cubrid tranlist $DB 2>/dev/null | grep -q 'sleep' && break; sleep 1; done
pid=$(pgrep -u $(id -u) -xf "cub_server $DB")
kill -9 $pid; wait $bg 2>/dev/null
for n in $(seq 1 30); do kill -0 $pid 2>/dev/null || break; sleep 1; done
srv start
dump $RUN/after.txt
if cmp -s $RUN/expected.txt $RUN/after.txt && [ $(wc -l < $RUN/after.txt) -eq $ROWS ]; then echo "recovery rows: SAME"; else echo "recovery rows: DIFF ($(diff $RUN/expected.txt $RUN/after.txt | grep -c '^[<>]') lines)"; fi
$CTL stop $DB | grep -E 'RESULT|MASTER'
echo "events: W=$(grep -c 'a=W ' $TR) R.rcv=$(grep -c 'p=rcv' $TR) R.cdc=$(grep -c 'p=cdc' $TR) R.ha=$(grep -c 'p=ha' $TR)"
