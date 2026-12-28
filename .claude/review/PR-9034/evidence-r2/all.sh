D=$(dirname $0)
bash $D/two.sh $1 s1 setup1.sql "update statistics on t with drop histogram"
bash $D/two.sh $1 s3 setup1.sql "update statistics on t"
bash $D/two.sh $1 s4 setup4.sql "update statistics on t with fullscan"
bash $D/two.sh $1 s5 setup4.sql "insert into t select 1, rownum from db_class a, db_class b limit 2000; insert into t select 2, rownum from db_class limit 20; commit; update statistics on t with fullscan"
