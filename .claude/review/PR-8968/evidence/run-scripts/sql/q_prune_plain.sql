SELECT /*+ ORDERED USE_NL */ COUNT(*), SUM(CAST(p.v AS NUMERIC(38,0))) FROM t, p WHERE p.k = t.k AND t.pad LIKE '%y%';
