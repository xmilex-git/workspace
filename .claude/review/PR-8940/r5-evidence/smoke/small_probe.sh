#!/bin/bash
# usage: bash small_probe.sh <install> <label> ; log bytes per row of updates where the first-stored column shrinks by the header growth and a later column changes (CBRD-28349 r4)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/xrun-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/x$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=xp$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
val () { local s="" i; for i in 1 2 3 4 5 6 7 8; do s="$s||md5(k||'$2$i')"; done; echo "substr(${s#||},1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
per_row () { printf "show log header;\n$1;\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
# mkx <table> <len a> <len b> <len c>: declared c, b, a so that a is stored first (variable columns go to disk in reverse order)
mkx () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, c varchar(300), b varchar(300), a varchar(300));
insert into $1 select k, $(val $4 c), $(val $3 b), $(val $2 a) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
mkx x1 20 60 30; mkx x2 20 40 30; mkx x3 20 200 30; mkx x4 20 60 30; mkx x5 20 90 30; mkx x6 36 60 30
vacuum_all; echo "X1 a 20->4, b 60, c 30 new (8->24): $(per_row "update x1 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "X2 a 20->4, b 40, c 30 new (8->24): $(per_row "update x2 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "X3 a 20->4, b 200, c 30 new (8->24): $(per_row "update x3 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "X4 a 20->4 only, b 60, c 30 (8->24): $(per_row "update x4 set a = substr(a,1,4)")"
vacuum_all; echo "X5 a 20->4, b 90, c 30 new (8->24): $(per_row "update x5 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "X6 a 36->20, b 60, c 30 new (8->24): $(per_row "update x6 set a = substr(a,1,20), c = $(val 30 n)")"
for t in x1 x2 x3 x4 x5 x6; do
  csql -u dba -c "select md5(group_concat(md5(a||b||c) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
