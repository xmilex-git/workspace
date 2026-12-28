SELECT COUNT(*), SUM(cnt) FROM (SELECT c.c_custkey, COUNT(*) cnt FROM customer c GROUP BY c.c_custkey) t;
