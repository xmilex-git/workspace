SET TRACE ON;
SELECT /*+ USE_HASH */ COUNT(*), SUM(CAST(u.v AS NUMERIC(38,0))), MIN(t.k), MAX(u.k) FROM t, u WHERE t.k = u.v AND u.pad LIKE '%x%';
SHOW TRACE;
