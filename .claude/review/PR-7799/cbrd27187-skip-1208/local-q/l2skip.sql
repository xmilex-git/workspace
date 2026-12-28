SELECT COUNT(*), SUM(s) FROM (SELECT /*+ ORDERED USE_NL */ l.l_orderkey, SUM(l.l_extendedprice) s FROM lineitem l FORCE INDEX (pk_lineitem), nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
