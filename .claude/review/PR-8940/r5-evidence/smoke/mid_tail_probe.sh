#!/bin/bash
# usage: bash mid_tail_probe.sh <install> <label> ; log bytes per row of updates whose split takes the middle and the records
# end differently (short tail), plus vacuumed single-varchar rows (CBRD-28349 r4)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/zrun-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/z$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=zp$LABEL; ROWS=2000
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
mkv () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, id int, v varchar(400));
insert into $1 select k, k, $(val 280 v) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
mkx z1 20 200 30; mkx z2 20 200 30; mkx z3 20 90 30; mkx z4 36 120 30; mkx z5 20 60 30; mkv z6; mkv z7
vacuum_all; echo "Z1 a 20->4, b 200, c 30 -> new 37 (8->24): $(per_row "update z1 set a = substr(a,1,4), c = $(val 37 n)")"
vacuum_all; echo "Z2 a 20->4, b 200, c 30 -> c||5 chars (8->24): $(per_row "update z2 set a = substr(a,1,4), c = c||substr(md5(k),1,5)")"
vacuum_all; echo "Z3 a 20->4, b 90, c 30 -> new 22 (8->24): $(per_row "update z3 set a = substr(a,1,4), c = $(val 22 n)")"
vacuum_all; echo "Z4 a 36->20, b 120, c 30 -> new 40 (8->24): $(per_row "update z4 set a = substr(a,1,20), c = $(val 40 n)")"
vacuum_all; echo "Z5 a 20->4, b 60, c 30 -> new 33 (8->24): $(per_row "update z5 set a = substr(a,1,4), c = $(val 33 n)")"
vacuum_all; echo "Z6 v 280 -> new 287 (8->24): $(per_row "update z6 set v = $(val 287 n)")"
vacuum_all; echo "Z7 id+1, v 280 -> v||7 chars (8->24): $(per_row "update z7 set id = id + 1, v = v||substr(md5(k),1,7)")"
for t in z1 z2 z3 z4 z5; do
  csql -u dba -c "select md5(group_concat(md5(a||b||c) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
for t in z6 z7; do
  csql -u dba -c "select md5(group_concat(md5(id||v) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
