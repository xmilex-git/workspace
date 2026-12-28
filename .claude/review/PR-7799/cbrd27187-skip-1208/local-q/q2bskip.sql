SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ c.c_custkey, COUNT(*) cnt FROM customer c FORCE INDEX (pk_customer), nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
