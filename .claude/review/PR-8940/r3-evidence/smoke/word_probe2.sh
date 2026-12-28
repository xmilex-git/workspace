#!/bin/bash
# usage: bash word_probe.sh <install> <label> ; log bytes per row where the 8-byte word count and the LZ4 size may disagree (CBRD-28349 r2)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/wrun3-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/v$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=wq$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
val () { local s="" i; for i in 1 2 3 4 5 6 7 8; do s="$s||md5(k||'$2$i')"; done; echo "substr(${s#||},1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
per_row () { printf "show log header;\n$1;\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
# mkw <table> <number of BIGINT columns> <length of z> : BIGINTs k*1000+7i, a = 20 chars, z after a
mkw () { local cols="" vals="" i; for i in $(seq 0 $(( $2 - 1 ))); do cols="$cols, b$i bigint"; vals="$vals, k*1000+$i*7"; done
csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key $cols, z varchar(400), a varchar(40));
insert into $1 select k $vals, $(val $3 z), $(val 20 a) from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
mkw w1 40 250; mkw w2 30 200; mkw w3 40 200; mkw w4 20 120; mkw w5 40 250; mkw w6 60 250
echo "rows: $(csql -u dba -c 'select count(*) from w1' $DB | grep -E '^ +[0-9]+' | tr -d ' ')"
vacuum_all; echo "W1 40 bigint, z 250, a 20->4 (8->24): $(per_row "update w1 set a = substr(a,1,4)")"
vacuum_all; echo "W2 30 bigint, z 200, a 20->4 (8->24): $(per_row "update w2 set a = substr(a,1,4)")"
vacuum_all; echo "W3 40 bigint, z 200, a 20->4 (8->24): $(per_row "update w3 set a = substr(a,1,4)")"
vacuum_all; echo "W4 20 bigint, z 120, a 20->4 (8->24): $(per_row "update w4 set a = substr(a,1,4)")"
vacuum_all; echo "W5 40 bigint, z 250, a new 20 chars (8->24): $(per_row "update w5 set a = $(val 20 n)")"
vacuum_all; echo "W6 60 bigint, z 250, a 20->4 (8->24): $(per_row "update w6 set a = substr(a,1,4)")"
for t in w1 w2 w3 w4 w5 w6; do
  csql -u dba -c "select md5(group_concat(md5(a||z||b0||b19) order by k separator '')) from $t" $DB | grep -E "'[0-9a-f]{32}'" | sed "s/^ */md5 $t: /"
done
$CTL stop $DB | grep -E 'RESULT|MASTER'
