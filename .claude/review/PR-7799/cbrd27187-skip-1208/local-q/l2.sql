SELECT COUNT(*), SUM(s) FROM (SELECT l.l_orderkey, SUM(l.l_extendedprice) s FROM lineitem l, nation n WHERE n.n_nationkey = 0 GROUP BY l.l_orderkey) t;
