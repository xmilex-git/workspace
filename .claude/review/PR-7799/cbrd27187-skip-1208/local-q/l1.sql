SELECT COUNT(*), SUM(cnt) FROM (SELECT l.l_orderkey, COUNT(*) cnt FROM lineitem l, nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
