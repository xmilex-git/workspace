SET TRACE ON;
select /*+ PARALLEL(4) */ count(*), sum(cast(id as numeric(38,0))), min(id), max(id) from t;
SHOW TRACE;
select /*+ NO_PARALLEL_SCAN */ count(*), sum(cast(id as numeric(38,0))), min(id), max(id) from t;
SHOW TRACE;
select id from t limit 1;
SHOW TRACE;
select /*+ PARALLEL(4) */ count(*), sum(cast(id as numeric(38,0))), min(id), max(id) from m;
SHOW TRACE;
