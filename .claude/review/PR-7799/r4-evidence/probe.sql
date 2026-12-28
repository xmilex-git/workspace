;plan simple
SET TRACE ON;
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL PARALLEL(4) */ a.k, COUNT(*) cnt FROM ta a FORCE INDEX (idx_k), tb b WHERE b.id = a.bid AND b.x <> 'z' GROUP BY a.k) t;
SHOW TRACE;
SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL NO_PARALLEL_SCAN */ a.k, COUNT(*) cnt FROM ta a FORCE INDEX (idx_k), tb b WHERE b.id = a.bid AND b.x <> 'z' GROUP BY a.k) t;
