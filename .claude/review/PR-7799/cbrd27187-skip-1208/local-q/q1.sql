SELECT COUNT(*) FROM (SELECT c.c_custkey, COUNT(*) FROM customer c GROUP BY c.c_custkey) t;
