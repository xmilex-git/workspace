SELECT COUNT(*), SUM(cnt) FROM (SELECT o.o_orderkey, COUNT(*) cnt FROM orders o, nation n WHERE n.n_nationkey = 0 GROUP BY o.o_orderkey) t;
