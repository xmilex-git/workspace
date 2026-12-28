#!/bin/bash
# usage: bash r5_probe.sh <install> <label> ; log bytes per row for the r5 shapes (CBRD-28349 review r5, head c862e3677d)
#  YJ: youngjinj 4867164317 (body h, m1, m2, t; h cut 63->47, m1 and t new 63, m2 kept at length N) = ties of records of the same length
#  YT: same but t = 'abcd'||t (record grows 4, tail = t) = a tie of records of different lengths, rest <= undo_length
#  R4: first stored column changes its first character only (probe range < 8 bytes)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/r5run-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/r5$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=r5$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
md () { echo "substr(md5(k||'$2a')||md5(k||'$2b')||md5(k||'$2c'),1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
per_row () { printf "show log header;\n$1;\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
# mkj <table> <m2 length>: declared t, m2, m1, h so the body order is h, m1, m2, t
mkj () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, t varchar(300), m2 varchar(300), m1 varchar(300), h varchar(300));
insert into $1 select k, $(md 63 ta), $(md $2 qa), $(md 63 ma), $(md 63 ha) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
for n in 39 43 47 51 55 63 71 75; do
  mkj yj$n $n
  vacuum_all; echo "YJ m2=$n h 63->47, m1 t new (8->24): $(per_row "update yj$n set h = substr(h,1,47), m1 = $(md 63 na), t = $(md 63 oa)")"
done
mkj yjs 63; vacuum_all; echo "YJS m2=63 h = substr(h,17), m1 t new (8->24): $(per_row "update yjs set h = substr(h,17), m1 = $(md 63 na), t = $(md 63 oa)")"
for n in 43 47 63; do
  mkj yt$n $n
  vacuum_all; echo "YT m2=$n h 63->47, m1 new, t = 'abcd'||t (8->24): $(per_row "update yt$n set h = substr(h,1,47), m1 = $(md 63 na), t = 'abcd'||t")"
done
mkj r4a 63; vacuum_all; echo "R4 h first char changed only (8->24): $(per_row "update r4a set h = 'x'||substr(h,2)")"
mkj r4b 63; vacuum_all; echo "R4B h 63->47 only (8->24): $(per_row "update r4b set h = substr(h,1,47)")"
for t in yj39 yj43 yj47 yj51 yj55 yj63 yj71 yj75 yjs yt43 yt47 yt63 r4a r4b; do
  csql -u dba -c "select md5(group_concat(md5(h||m1||m2||t) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
