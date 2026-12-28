#!/bin/bash
# usage: bash hm_probe.sh <install> <label>
# r4 threshold of the equal-header tail (16 bytes); after the other reviewer's shapes (PR 8940 comment 4841940807): one varchar of 280 chars, 2,000 rows;
# in one transaction "update id = id + 1" then an update that changes v's length (equal header
# lengths). Prints log bytes per row of the first update alone (B) and of both (A); A - B is the
# second update's share.
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/hm2-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=hk$LABEL; ROWS=2000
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
for t in tb tk12 tk16 tk20 tk24; do mktab $t; done
echo "rows: $(csql -u dba -c 'select count(*) from tk16' $DB | grep -E '^ +[0-9]+' | tr -d ' ')"
$CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1
B=$(per_row "update tb set id = id + 1;")
K12=$(per_row "update tk12 set id = id + 1; update tk12 set v = $(vs 274 n) || substr(v, 269, 12);")
K16=$(per_row "update tk16 set id = id + 1; update tk16 set v = $(vs 270 n) || substr(v, 265, 16);")
K20=$(per_row "update tk20 set id = id + 1; update tk20 set v = $(vs 266 n) || substr(v, 261, 20);")
K24=$(per_row "update tk24 set id = id + 1; update tk24 set v = $(vs 262 n) || substr(v, 257, 24);")
echo "B first update alone: $B"
echo "K12 last 12 kept, 6 longer: $K12 second $((K12 - B))"
echo "K16 last 16 kept, 6 longer: $K16 second $((K16 - B))"
echo "K20 last 20 kept, 6 longer: $K20 second $((K20 - B))"
echo "K24 last 24 kept, 6 longer: $K24 second $((K24 - B))"
echo "len: $(csql -u dba -c 'select max(length(v)), min(length(v)) from tk16' $DB | grep -E '^ +[0-9]+' | tr -s ' ')"
$CTL stop $DB | grep -E 'RESULT|MASTER'
