SELECT COUNT(*), SUM(cnt) FROM (SELECT l.l_partkey, COUNT(*) cnt FROM lineitem l, supplier s WHERE l.l_suppkey = s.s_suppkey AND s.s_nationkey = 3 GROUP BY l.l_partkey) t;
