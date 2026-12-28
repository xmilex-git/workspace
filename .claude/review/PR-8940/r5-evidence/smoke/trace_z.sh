#!/bin/bash
# usage: bash trace_z.sh <install> <label> [mutant]  -- PR 8940 r5: trace_mid.sh on a table (k, c, b, a) whose first stored column a (20) is cut by the header growth (16) while the last c (30) gets a longer new value: the redo body before the tail passes the undo record, the head probes and keeps log_diff (r4 split without a probe)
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
dump () { csql -u dba -c "select k, md5(a||b||c) from t order by k" $DB | grep -E "^ +[0-9]+ +'[0-9a-f]{32}'" > $1; }
vac () { $CTL stop $DB > /dev/null; cubrid vacuumdb -S $DB > /dev/null 2>&1; srv start; }
(cd $RUN/db && cubrid createdb -r $DB --db-volume-size=64M --log-volume-size=64M en_US > $RUN/createdb.log 2>&1) || exit 1
srv start
q <<SQL
create table t (k int primary key, c varchar(300), b varchar(300), a varchar(300));
insert into t select k, $(val 30 ic), $(val 150 ib)||$(val 50 jb), $(val 20 ia)
    from (select rownum k from db_class a, db_class b limit $ROWS) x;
SQL
q <<SQL
update t set c = $(val 30 u1);
update t set b = $(val 150 u2)||$(val 50 v2);
SQL
vac
start_time=$(date +%d-%m-%Y:%H:%M:%S); sleep 2
q <<SQL
update t set a = substr(a, 1, 4), c = $(val 37 z1);
SQL
vac
q <<SQL
update t set a = a||substr(md5(k), 1, 16), c = c||substr(md5(k), 1, 5);
SQL
sleep 2; end_time=$(date +%d-%m-%Y:%H:%M:%S)
echo "" | cubrid flashback $DB -s $start_time -e $end_time dba.t > $RUN/fb_summary.txt 2>&1
for tid in $(awk '$1 ~ /^[0-9]+$/ && $2 == "DBA" { print $1 }' $RUN/fb_summary.txt); do
  echo "$tid" | cubrid flashback $DB -s $start_time -e $end_time dba.t >> $RUN/fb_statements.txt 2>&1
done
echo "flashback updates: $(grep -c '^update ' $RUN/fb_statements.txt 2>/dev/null)"
vac
q <<SQL
update t set a = substr(a, 1, 4), c = $(val 37 z2);
update t set b = $(val 150 u5)||$(val 50 v5);
SQL
dump $RUN/expected.txt
printf "update t set c = $(val 37 u7);\nupdate t set b = $(val 150 u8)||$(val 50 v8);\nselect sleep (60);\n" | csql -u dba --no-auto-commit $DB > /dev/null 2>&1 &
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
