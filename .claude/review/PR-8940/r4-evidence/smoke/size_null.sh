#!/bin/bash
# usage: bash size_ab.sh <install> <label> ; log bytes per row for update shapes (CBRD-28349 review)
INST=$1; LABEL=$2
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
RUN=$WS/.git_ignored_dir/scratch/pr8940/runtime/run3-$LABEL
export CUBRID=$INST PATH=$INST/bin:$PATH CUBRID_DATABASES=$RUN/dbs CUBRID_TMP=$HOME/ctmp/$LABEL LD_LIBRARY_PATH=$INST/lib
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "wrong cubrid: $(command -v cubrid)"; exit 1; }
DB=nl$LABEL; ROWS=2000
mkdir -p $RUN/dbs $RUN/$DB $CUBRID_TMP; cd $RUN
touch $RUN/dbs/databases.txt
val () { echo "substr(md5(k||'$2a')||md5(k||'$2b')||md5(k||'$2c')||md5(k||'$2d')||md5(k||'$2e'),1,$1)"; }
vacuum_all () { $CTL stop $DB > /dev/null 2>&1; cubrid vacuumdb -S $DB > vac.log 2>&1 || echo "vacuumdb rc=$?"; $CTL start $DB > /dev/null 2>&1; }
per_row () { printf "show log header;\n$1;\ncommit;\nshow log header;\n" | csql -u dba -l --no-auto-commit $DB 2>/dev/null \
  | awk -v n=$ROWS '/Current_append/ { gsub (/[^0-9|]/, "", $NF); split ($NF, a, "|"); v[++c] = a[1] * 16384 + a[2] } END { if (c == 2) printf "%d", (v[2] - v[1]) / n; else printf "-1" }'; }
mktab () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, f0 varchar(200), f1 varchar(200), f2 varchar(200), f3 varchar(200), f4 varchar(200),
                f5 varchar(200), f6 varchar(200), f7 varchar(200), f8 varchar(200), f9 varchar(200));
insert into $1 select k, $(val 100 i0), $(val 100 i1), $(val 100 i2), $(val 100 i3), $(val 100 i4),
         $(val 100 i5), $(val 100 i6), $(val 100 i7), $(val 100 i8), $(val 100 i9)
    from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
(cd $RUN/$DB && cubrid createdb -r $DB --db-volume-size=128M --log-volume-size=128M en_US > $RUN/createdb.log 2>&1) || { echo createdb failed; cat createdb.log; exit 1; }
$CTL start $DB | grep RESULT
mkt () { csql -u dba $DB > /dev/null 2>&1 <<SQL
create table $1 (k int primary key, f0 varchar(200), f1 varchar(200), f2 varchar(200), f3 varchar(200), f4 varchar(200),
                f5 varchar(200), f6 varchar(200), f7 varchar(200), f8 varchar(200), f9 varchar(200));
insert into $1 select k, $(val 100 i0), $(val 100 i1), $(val 100 i2), $(val 100 i3), $(val 100 i4),
         $(val 100 i5), $(val 100 i6), $(val 100 i7), $(val 100 i8), $(val $2 i9)
    from (select rownum k from db_class a, db_class b, db_class c limit $ROWS) x;
SQL
}
mkt t6 7;  echo "S6 f9 7 chars -> NULL right after insert (16->24): $(per_row "update t6 set f9 = NULL")"
mkt t7 15; vacuum_all; echo "S7 f9 15 chars -> NULL after vacuum (8->24): $(per_row "update t7 set f9 = NULL")"
mkt t8 15; vacuum_all; echo "S8 f9 15 chars -> '' after vacuum (8->24): $(per_row "update t8 set f9 = ''")"
mkt t9 100; vacuum_all; echo "S9 f5 shrink 100->84 after vacuum (8->24): $(per_row "update t9 set f5 = substr(f5,1,84)")"
$CTL stop $DB | grep -E 'RESULT|MASTER'
