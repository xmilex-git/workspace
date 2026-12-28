SELECT COUNT(*) FROM (SELECT c.c_custkey, COUNT(*) FROM customer c, nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
