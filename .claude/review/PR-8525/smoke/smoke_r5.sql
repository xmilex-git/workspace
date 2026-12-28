-- r5 smoke: hash join keys of mixed types through the runtime filter (row and batch path) and the batch hash build
-- vs the nested loop join. Each pair prints HJ and NL aggregates; they must match.
DROP TABLE IF EXISTS tb, ts;
CREATE TABLE tb (r INT, i INT, si SMALLINT, bi BIGINT, n NUMERIC(12,3), d DOUBLE, f FLOAT,
                 v VARCHAR(20) COLLATE utf8_en_ci, c CHAR(10), pad VARCHAR(200));
CREATE TABLE ts (i INT, bi BIGINT, nn NUMERIC(20,2), dd DOUBLE, v VARCHAR(20) COLLATE utf8_en_ci, vc VARCHAR(10));

INSERT INTO tb
SELECT r, (r MOD 1000) - 500, (r MOD 1000) - 500, (r MOD 1000) - 500,
       CASE WHEN r MOD 7 = 0 THEN (r MOD 1000) - 500 + 0.5 ELSE (r MOD 1000) - 500 END,
       CASE WHEN r MOD 1000 = 500 AND r MOD 2 = 1 THEN -0.0 ELSE (r MOD 1000) - 500 END,
       (r MOD 1000) - 500,
       CASE WHEN r MOD 2 = 0 THEN 'K' || ((r MOD 1000) - 500) ELSE 'k' || ((r MOD 1000) - 500) END,
       'c' || ((r MOD 1000) - 500),
       MD5 (r) || MD5 (r + 1) || MD5 (r + 2)
FROM (SELECT ROWNUM r FROM db_class a, db_class b, db_class c LIMIT 120000) x;

INSERT INTO ts
SELECT k, k, k, k, 'k' || k, 'c' || k
FROM (SELECT ROWNUM * 20 - 520 k FROM db_class LIMIT 50) y;
INSERT INTO ts VALUES (0, 0, 0, 0.0, 'K0', 'c0');
UPDATE STATISTICS ON tb, ts WITH FULLSCAN;

;plan detail
SET TRACE ON;

-- J1 INT = INT
SELECT /*+ ORDERED USE_HASH */ 'J1 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.i;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J1 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.i;
-- J2 SMALLINT = BIGINT
SELECT /*+ ORDERED USE_HASH */ 'J2 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.si = ts.bi;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J2 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.si = ts.bi;
-- J3 BIGINT = NUMERIC(20,2)
SELECT /*+ ORDERED USE_HASH */ 'J3 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.bi = ts.nn;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J3 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.bi = ts.nn;
-- J4 INT = DOUBLE (two hash types: common domain)
SELECT /*+ ORDERED USE_HASH */ 'J4 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.dd;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J4 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.dd;
-- J5 FLOAT = DOUBLE
SELECT /*+ ORDERED USE_HASH */ 'J5 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.f = ts.dd;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J5 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.f = ts.dd;
-- J6 NUMERIC(12,3) = INT
SELECT /*+ ORDERED USE_HASH */ 'J6 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.n = ts.i;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J6 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.n = ts.i;
-- J7 VARCHAR utf8_en_ci (case differs)
SELECT /*+ ORDERED USE_HASH */ 'J7 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.v = ts.v;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J7 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.v = ts.v;
-- J8 CHAR(10) = VARCHAR (trailing spaces)
SELECT /*+ ORDERED USE_HASH */ 'J8 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.c = ts.vc;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J8 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.c = ts.vc;
-- J9 two keys INT, BIGINT
SELECT /*+ ORDERED USE_HASH */ 'J9 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.i AND tb.bi = ts.bi;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J9 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.i = ts.i AND tb.bi = ts.bi;
-- J10 DOUBLE = DOUBLE with -0.0 and 0.0
SELECT /*+ ORDERED USE_HASH */ 'J10 HJ', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.d = ts.dd;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'J10 NL', COUNT (*), SUM (tb.r) FROM tb, ts WHERE tb.d = ts.dd;
-- B1..B3 build side is the big table: the batch hash build
SELECT /*+ ORDERED USE_HASH */ 'B1 HJ', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.nn = tb.bi;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'B1 NL', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.nn = tb.bi;
SELECT /*+ ORDERED USE_HASH */ 'B2 HJ', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.i = tb.i AND ts.bi = tb.bi;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'B2 NL', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.i = tb.i AND ts.bi = tb.bi;
SELECT /*+ ORDERED USE_HASH */ 'B3 HJ', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.dd = tb.n;
SHOW TRACE;
SELECT /*+ ORDERED USE_NL */ 'B3 NL', COUNT (*), SUM (tb.r) FROM ts, tb WHERE ts.dd = tb.n;
