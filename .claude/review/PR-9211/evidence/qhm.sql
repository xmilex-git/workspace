create table t9211(x int);
insert into t9211 values (1),(2),(3);
WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT /*+ ORDERED */ c.n+1 FROM (SELECT /*+ NO_MERGE */ x FROM t9211 ORDER BY x LIMIT 1000000) d, c WHERE d.x=1 AND c.n<4) SELECT n FROM c ORDER BY n;
create table t9211b(k int); insert into t9211b values (1),(2);
create class sup9211(k int); create class sub9211 under sup9211;
insert into sup9211 values (1); insert into sub9211 values (2);
SELECT /*+ ORDERED USE_NL */ d.k, s.k FROM (SELECT /*+ NO_MERGE */ k FROM t9211b ORDER BY k) d, ALL sup9211 s WHERE d.k=s.k;
ROLLBACK;
