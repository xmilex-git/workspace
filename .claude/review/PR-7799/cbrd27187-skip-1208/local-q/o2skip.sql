SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ o.o_custkey, COUNT(*) cnt FROM orders o FORCE INDEX (fk_orders_customer), nation n WHERE n.n_nationkey = 0 GROUP BY o.o_custkey) t;
