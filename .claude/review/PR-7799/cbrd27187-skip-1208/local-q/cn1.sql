SELECT COUNT(*), SUM(cnt) FROM (SELECT c.c_custkey, COUNT(*) cnt, MAX(n.n_name) nm FROM customer c, nation n WHERE c.c_nationkey = n.n_nationkey GROUP BY c.c_custkey) t;
