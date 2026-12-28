l=$1; for r in 1 2 3; do
bash perf1.sh $l "select v from h16 where id = ?" 2000
bash perf1.sh $l "update h16 set v = v + 1 where id = ?" 100
bash perf1.sh $l "select /*+ no_subquery_cache */ sum((select v from h64 where h64.id = o.id)) from o" 8
bash perf1.sh $l "insert into tn9 (id, v) values (1, 1) on duplicate key update v = (select max(v) from h16 where id = 3)" 100
done
