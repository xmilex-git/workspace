SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ o.o_orderkey, COUNT(*) cnt FROM orders o FORCE INDEX (pk_orders), nation n WHERE n.n_nationkey = 0 GROUP BY o.o_orderkey) t;
