#!/bin/bash
# one build: a database of its own, results with and without the hint, then the plans
D=$1; L=$2; export CUBRID=$D/rt/$L/CUBRID CUBRID_DATABASES=$D/db/$L CUBRID_TMP=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9543/db/$L
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib CUBRID_DATA_BUFFER_SIZE=512M
O=$D/out/$L; mkdir -p $O $CUBRID_DATABASES; cd $CUBRID_DATABASES; touch databases.txt
cubrid createdb --db-volume-size=128M --log-volume-size=128M r3 en_US.utf8 > $O/create.log 2>&1 || { echo "$L createdb failed"; exit 1; }
q(){ csql -S -u dba r3 -i "$1" -o "$2" 2> "$2.err"; }
q $D/sql/load.sql $O/load.txt
cat > tl.sql <<'S'
create table t_loose (a int, b int, c int); create index i_loose_abc on t_loose (a, b, c);
insert into t_loose select mod (rownum, 5), mod (rownum, 11), rownum from db_class x, db_class y, db_class z limit 5000;
update statistics on t_loose with fullscan;
S
q tl.sql $O/tl.txt
for f in o r c w p; do for h in H U; do t=""; [ $h = H ] && t='/*+ INDEX_LS */'; sed "s#%H#$t#g" $D/sql/$f.sql > $f-$h.sql; q $f-$h.sql $O/$f-$h.txt; done
 { echo "set optimization level 513;"; cat $f-H.sql; } > $f-P.sql; q $f-P.sql $O/$f-P.txt; done
q $D/sql/post2.sql $O/post2.txt
q $D/sql/matrix.sql $O/matrix.txt
{ echo "set optimization level 513;"; cat $D/sql/matrix.sql; } > mp.sql; q mp.sql $O/matrix-P.txt
echo "$L done $SECONDS s"
