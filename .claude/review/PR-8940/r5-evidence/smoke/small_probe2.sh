#!/bin/bash
# usage: bash small_probe2.sh <install> <label> ; rows above the zip threshold where the part before the shared tail is short (CBRD-28349 r4)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/yrun-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/y$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=yp$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
val () { local s="" i; for i in 1 2 3 4 5 6 7 8; do s="$s||md5(k||'$2$i')"; done; echo "substr(${s#||},1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
per_row () { printf "show log header;\n$1;\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
# mky <table> <a> <b> <c> <d>: declared d, c, b, a, so the disk order is a, b, c, d
mky () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, d varchar(300), c varchar(300), b varchar(300), a varchar(300));
insert into $1 select k, $(val $5 d), $(val $4 c), $(val $3 b), $(val $2 a) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
mky y1 20 60 30 200; mky y2 20 40 20 250; mky y3 20 80 30 200; mky y4 20 60 30 200; mky y5 20 200 30 200; mky y6 20 60 30 200
vacuum_all; echo "Y1 a 20->4, b 60, c 30 new, d 200 (8->24): $(per_row "update y1 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "Y2 a 20->4, b 40, c 20 new, d 250 (8->24): $(per_row "update y2 set a = substr(a,1,4), c = $(val 20 n)")"
vacuum_all; echo "Y3 a 20->4, b 80, c 30 new, d 200 (8->24): $(per_row "update y3 set a = substr(a,1,4), c = $(val 30 n)")"
vacuum_all; echo "Y4 c 30 new only, b 60, d 200 (8->24): $(per_row "update y4 set c = $(val 30 n)")"
vacuum_all; echo "Y5 a 20->4, b 200, c 30 new, d 200 (8->24): $(per_row "update y5 set a = substr(a,1,4), c = $(val 30 n)")"
y6a=$(per_row "update y6 set c = $(val 30 m)"); echo "Y6 no vacuum, c 30 new, then a 20->4 + c new (24->24): first $y6a, second $(per_row "update y6 set a = substr(a,1,4), c = $(val 30 n)")"
for t in y1 y2 y3 y4 y5 y6; do
  csql -u dba -c "select md5(group_concat(md5(a||b||c||d) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
