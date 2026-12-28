SELECT COUNT(*), SUM(cnt) FROM (SELECT ps.ps_partkey, COUNT(*) cnt FROM partsupp ps, supplier s WHERE ps.ps_suppkey = s.s_suppkey AND s.s_nationkey = 3 GROUP BY ps.ps_partkey) t;
