-- Q1 int key desc, wide non-key column, order checksum
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.k), sum(cast(x.rn as numeric(38,0))*x.id), max(length(x.c)) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.k, d.id, d.c FROM (SELECT /*+ NO_MERGE */ k, id, c FROM t1 ORDER BY k desc, id LIMIT 100000000) d) x;
-- Q2 varchar key with NULLs and duplicates
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id), count(x.s) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.s, d.id FROM (SELECT /*+ NO_MERGE */ s, id, n FROM t1 ORDER BY s, n LIMIT 100000000) d) x;
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.s, d.id FROM (SELECT /*+ NO_MERGE */ s, id FROM t1 ORDER BY s desc nulls first LIMIT 100000000) d) x WHERE x.s IS NULL OR x.rn < 10;
-- Q3 orderby_num in the select list, FOR ORDERBY_NUM range, LIMIT offset
SELECT * FROM (SELECT /*+ NO_MERGE */ id, k, ORDERBY_NUM() o FROM t1 ORDER BY k, id FOR ORDERBY_NUM() BETWEEN 100000 AND 100005) d;
SELECT * FROM (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k, id LIMIT 150000, 5) d;
SELECT count(*), sum(cast(d.o as numeric(38,0))*d.id) FROM (SELECT /*+ NO_MERGE */ id, k, ORDERBY_NUM() o FROM t1 WHERE k < 20000 ORDER BY k desc, id FOR ORDERBY_NUM() <= 70000) d;
-- Q4 CONNECT BY inside the derived table
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id), sum(x.lv) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.* FROM (SELECT /*+ NO_MERGE */ id, level lv, name FROM temp_tree START WITH pid IS NULL CONNECT BY PRIOR id = pid ORDER BY name LIMIT 100000000) d) x;
-- Q5 set column
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.* FROM (SELECT /*+ NO_MERGE */ id, k, cs FROM tset ORDER BY k desc, id LIMIT 100000000) d) x;
SELECT * FROM (SELECT /*+ NO_MERGE */ id, k, cs FROM tset ORDER BY k desc, id LIMIT 100000000) d WHERE ROWNUM <= 5;
-- Q6 long records: key over 32K, wide non-key column
SELECT ROWNUM, d.id, length(d.k), md5(d.v) FROM (SELECT /*+ NO_MERGE */ id, k, v FROM tlong ORDER BY k desc LIMIT 100000000) d WHERE ROWNUM <= 6;
SELECT ROWNUM, d.id, length(d.v), md5(d.v) FROM (SELECT /*+ NO_MERGE */ id, v FROM tlong ORDER BY id desc LIMIT 100000000) d WHERE ROWNUM <= 6;
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.id FROM (SELECT /*+ NO_MERGE */ id, v FROM tlong ORDER BY v LIMIT 100000000) d) x;
SELECT d.id, length(d.v) FROM (SELECT /*+ NO_MERGE */ id, v FROM tlong WHERE id = 7 ORDER BY v LIMIT 10) d;
-- Q7 hash join inside the subquery
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.k) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.* FROM (SELECT /*+ NO_MERGE USE_HASH */ t1.k, t2.v FROM t1, t2 WHERE t1.id = t2.id ORDER BY t2.v, t1.k LIMIT 100000000) d) x;
-- Q8 parent nested loop join, derived table outer, index inner
SELECT /*+ ORDERED USE_NL */ count(*), sum(cast(t1.id as numeric(38,0))*d.id) FROM (SELECT /*+ NO_MERGE */ g, id FROM t2 ORDER BY g, id LIMIT 100000000) d, t1 WHERE t1.k = d.g;
-- Q9 parent hash join, derived table outer
SELECT /*+ ORDERED USE_HASH */ count(*), sum(cast(t2.id as numeric(38,0))*d.id) FROM (SELECT /*+ NO_MERGE */ k, id FROM t1 ORDER BY k LIMIT 100000000) d, t2 WHERE d.k = t2.g;
-- Q10 parent merge join
SELECT /*+ ORDERED USE_MERGE */ count(*), sum(cast(t2.id as numeric(38,0))*d.id) FROM (SELECT /*+ NO_MERGE */ k, id FROM t1 ORDER BY k LIMIT 100000000) d, t2 WHERE d.k = t2.g;
-- Q11 parent stops early, EXISTS
SELECT * FROM (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k, id LIMIT 100000000) d WHERE ROWNUM <= 3;
SELECT count(*) FROM t2 WHERE EXISTS (SELECT 1 FROM (SELECT /*+ NO_MERGE */ k FROM t1 ORDER BY k LIMIT 1000000) d WHERE d.k = t2.g);
SELECT * FROM (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k, id LIMIT 100000000) d WHERE ROWNUM <= 3;
-- Q12 INSERT ... SELECT
CREATE TABLE tins (rn int, k int, id int);
INSERT INTO tins SELECT ROWNUM, d.k, d.id FROM (SELECT /*+ NO_MERGE */ k, id FROM t1 ORDER BY k desc, id LIMIT 100000000) d;
SELECT count(*), sum(cast(rn as numeric(38,0))*id) FROM tins;
DROP TABLE tins;
-- Q13 small derived table with NULL
SELECT * FROM (SELECT /*+ NO_MERGE */ * FROM tsmall ORDER BY k desc, id LIMIT 100) d;
SELECT * FROM (SELECT /*+ NO_MERGE */ * FROM tsmall ORDER BY k, id LIMIT 100) d WHERE d.v > 'a';
-- Q14 UNION ALL of two derived tables
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, u.id FROM (SELECT d.id FROM (SELECT /*+ NO_MERGE */ id FROM t2 ORDER BY v LIMIT 100000000) d UNION ALL SELECT e.id FROM (SELECT /*+ NO_MERGE */ id FROM t2 ORDER BY g desc, id LIMIT 100000000) e) u) x;
-- Q15 parent GROUP BY and analytic
SELECT mod(x.k,7) m, count(*), min(x.rn), max(x.rn) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d.k FROM (SELECT /*+ NO_MERGE */ k, id FROM t1 ORDER BY k, id LIMIT 100000000) d) x GROUP BY mod(x.k,7) ORDER BY 1;
SELECT count(*), sum(cast(r as numeric(38,0))*id) FROM (SELECT /*+ NO_MERGE */ d.id, row_number() over (order by d.k, d.id) r FROM (SELECT /*+ NO_MERGE */ k, id FROM t1 ORDER BY id desc LIMIT 100000000) d) y;
-- Q16 CTE referenced twice
WITH c AS (SELECT /*+ NO_MERGE */ g, id FROM t2 ORDER BY g, id LIMIT 3000) SELECT count(*), sum(cast(a.id as numeric(38,0))*b.id) FROM c a, c b WHERE a.g = b.g;
WITH c AS (SELECT /*+ NO_MERGE */ g, id FROM t2 ORDER BY g desc, id LIMIT 100000000) SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, c.id FROM c) x;
-- Q17 nested ORDER BY derived tables
SELECT count(*), sum(cast(x.rn as numeric(38,0))*x.id) FROM (SELECT /*+ NO_MERGE */ ROWNUM rn, d2.id FROM (SELECT /*+ NO_MERGE */ d1.id, d1.k FROM (SELECT /*+ NO_MERGE */ id, k, s FROM t1 ORDER BY s, id LIMIT 100000000) d1 ORDER BY d1.k desc, d1.id LIMIT 100000000) d2) x;
-- Q18 DISTINCT inside, aggregate parent BUILDVALUE
SELECT count(*), max(d.k), min(d.s) FROM (SELECT /*+ NO_MERGE */ DISTINCT k, s FROM t1 ORDER BY k LIMIT 100000000) d;
SELECT sum(d.k), count(*) FROM (SELECT /*+ NO_MERGE */ k FROM t1 WHERE id < 100 ORDER BY k LIMIT 100000000) d;
-- Q19 correlated scalar subquery over a derived table
SELECT t2.id, (SELECT max(e.k) FROM (SELECT /*+ NO_MERGE */ k FROM t1 ORDER BY k LIMIT 5) e WHERE e.k <= t2.id) FROM t2 WHERE t2.id < 6;
-- Q20 derived table in a WHERE IN subquery of UPDATE, rolled back
UPDATE t2 SET v = 'u' WHERE id IN (SELECT d.id FROM (SELECT /*+ NO_MERGE */ id FROM t1 ORDER BY k LIMIT 100) d);
SELECT count(*) FROM t2 WHERE v = 'u';
ROLLBACK;
