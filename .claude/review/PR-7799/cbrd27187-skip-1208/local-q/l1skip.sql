SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL */ l.l_orderkey, COUNT(*) cnt FROM lineitem l FORCE INDEX (pk_lineitem), nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
