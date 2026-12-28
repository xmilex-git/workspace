SELECT COUNT(*), SUM(cnt) FROM (SELECT c.c_custkey, COUNT(*) cnt FROM customer c, nation n WHERE n.n_nationkey = 0 GROUP BY c.c_custkey) t;
