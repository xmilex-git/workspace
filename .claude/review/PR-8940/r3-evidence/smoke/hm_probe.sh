#!/bin/bash
# usage: bash hm_probe.sh <install> <label>
# The other reviewer's shapes (PR 8940 comment 4841940807): one varchar of 280 chars, 2,000 rows;
# in one transaction "update id = id + 1" then an update that changes v's length (equal header
# lengths). Prints log bytes per row of the first update alone (B) and of both (A); A - B is the
# second update's share.
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/hm-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=hm$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
vs () { local e="md5(k||'$2'||1)" i; for i in 2 3 4 5 6 7 8 9 10; do e="$e||md5(k||'$2'||$i)"; done; echo "substr($e,1,$1)"; }
per_row () { printf "show log header;\n$1\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
mktab () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, id int, v varchar(400));
insert into $1 select k, k, $(vs 280 i) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
for t in tb tn7 tk8 tk40; do mktab $t; done
echo "rows: $(csql -u dba -c 'select count(*) from tk40' $DB | grep -E '^ +[0-9]+' | tr -d ' ')"
$CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1
B=$(per_row "update tb set id = id + 1;")
N7=$(per_row "update tn7 set id = id + 1; update tn7 set v = $(vs 287 n);")
K8=$(per_row "update tk8 set id = id + 1; update tk8 set v = $(vs 278 n) || substr(v, 273, 8);")
K40=$(per_row "update tk40 set id = id + 1; update tk40 set v = $(vs 248 n) || substr(v, 241, 40);")
echo "B first update alone: $B"
echo "N7 new value, 7 longer: $N7 second $((N7 - B))"
echo "K8 last 8 kept, 6 longer: $K8 second $((K8 - B))"
echo "K40 last 40 kept, 8 longer: $K40 second $((K40 - B))"
echo "len: $(csql -u dba -c 'select max(length(v)), min(length(v)) from tk8' $DB | grep -E '^ +[0-9]+' | tr -s ' ')"
$CTL stop $DB | grep -E 'RESULT|MASTER'
