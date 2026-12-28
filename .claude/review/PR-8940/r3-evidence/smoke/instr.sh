#!/bin/bash
# usage: bash instr.sh <install> <label> ; cub_server instructions:u of a 200,000-row update after vacuum (S0 shape), 2 runs (CBRD-28349 r2)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/irun-$LABEL; O=$WS/.git_ignored_dir/scratch/pr8940/r3/out
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/i$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=in$LABEL; ROWS=200000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
val () { echo "substr(md5(k||'$2a')||md5(k||'$2b')||md5(k||'$2c')||md5(k||'$2d')||md5(k||'$2e'),1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=512M --log-volume-size=512M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; exit 1; }
$CTL start $DB | grep RESULT
csql -u dba $DB > /dev/null 2>&1 <<SQL
create table t (k int primary key, f0 varchar(200), f1 varchar(200), f2 varchar(200), f3 varchar(200), f4 varchar(200),
                f5 varchar(200), f6 varchar(200), f7 varchar(200), f8 varchar(200), f9 varchar(200));
insert into t select k, $(val 100 i0), $(val 100 i1), $(val 100 i2), $(val 100 i3), $(val 100 i4),
         $(val 100 i5), $(val 100 i6), $(val 100 i7), $(val 100 i8), $(val 100 i9)
    from (select rownum k from db_class a, db_class b, db_class c, db_class d limit $ROWS) x;
SQL
echo "rows: $(csql -u dba -c 'select count(*) from t' $DB | grep -E '^ +[0-9]+' | tr -d ' ')"
for i in 1 2; do
  vacuum_all
  pid=$(pgrep -u $(id -u) -xf "cub_server $DB")
  perf stat -e instructions:u -x, -o $O/instr-$LABEL-$i.csv -p $pid & pp=$!
  sleep 1
  t0=$(date +%s.%N); csql -u dba -c "update t set f3 = $(val 100 u$i)" $DB > /dev/null 2>&1; t1=$(date +%s.%N)
  kill -INT $pp; wait $pp
  echo "run $i: instructions:u $(grep instructions $O/instr-$LABEL-$i.csv | cut -d, -f1) wall $(echo "$t1 - $t0" | bc) s"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
