UPDATE t2 a, (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k desc, id LIMIT 5000) d SET a.v = cast(d.k as varchar) WHERE a.id = d.id;
SELECT count(*), sum(cast(id as numeric(38,0))*length(v)) FROM t2 WHERE v NOT LIKE '%a%';
DELETE a FROM t2 a, (SELECT /*+ NO_MERGE */ id FROM t1 ORDER BY k LIMIT 3000) d WHERE a.id = d.id;
SELECT count(*) FROM t2;
MERGE INTO tsmall s USING (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k desc, id LIMIT 10) d ON (s.id = d.id) WHEN MATCHED THEN UPDATE SET s.k = d.k WHEN NOT MATCHED THEN INSERT VALUES (d.id, d.k, 'm');
SELECT * FROM tsmall ORDER BY id;
INSERT INTO tsmall (id, k, v) SELECT d.id, d.k, 'i' FROM (SELECT /*+ NO_MERGE */ id, k FROM t1 ORDER BY k desc, id LIMIT 3) d;
SELECT * FROM tsmall ORDER BY id;
ROLLBACK;
