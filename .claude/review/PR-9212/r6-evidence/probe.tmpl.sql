-- PR 9212 r6 review probes: the shapes f0f8b4cd25..3a98295600 newly reads in parallel, with an order-observing consumer.
-- PRM = signature SQL promises (sort keys, probe order); TIE = order SQL does not promise (ties, join inner order).
drop table if exists px_ord, px_key, px_res2;
create table px_ord (id int primary key, a int, c int, b varchar(256));
insert into px_ord
select rownum, mod(rownum * 7919, 100003), mod(rownum, 10), concat(md5(rownum), md5(rownum + 1), md5(rownum + 2), md5(rownum + 3), md5(rownum + 4), md5(rownum + 5), md5(rownum + 6), md5(rownum + 7))
from db_class x, db_class y, db_class z limit 20000;
create index i_ord_a_id on px_ord (a, id);
update statistics on px_ord;
create table px_key (id int primary key, d int);
insert into px_key select id, c from px_ord;
update statistics on px_key;
create table px_res2 (k int auto_increment primary key, a int, c int, id int);

-- P1 hash build input is a view forwarding an ordered view; INSERT reads the join in order, the ordered x probes
evaluate 'P1 hash build input';
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @X@ x, @Y@ y where x.id div 4 = y.g;
select 'P1 run1', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @X@ x, @Y@ y where x.id div 4 = y.g;
select 'P1 run2', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ x.a, x.c, y.id from @X@ x, @YT@ y where x.id div 4 = y.g;
select 'P1 twin', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;

-- P2 NL inner view under INSERT: the block reads in order, so the inner view keeps its order
evaluate 'P2 NL inner';
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_NL(y) */ x.a, x.c, y.id from @XS@ x, @Y@ y where x.id div 4 = y.g;
select 'P2 run1', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_NL(y) */ x.a, x.c, y.id from @XS@ x, @Y@ y where x.id div 4 = y.g;
select 'P2 run2', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_NL(y) NO_PARALLEL_SCAN */ x.a, x.c, y.id from @XS@ x, @YT@ y where x.id div 4 = y.g;
select 'P2 twin', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;

-- P3 DISTINCT over a forwarding view; P3b DISTINCT ORDER BY c (ties broken by the full-column sort of DISTINCT)
evaluate 'P3 DISTINCT';
truncate table px_res2;
insert into px_res2 (a, c, id) select d.a, d.c, d.id from (select /*+ recompile */ distinct y.a, y.c, y.id from @Y@ y) d;
select 'P3 run1', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select d.a, d.c, d.id from (select /*+ recompile */ distinct y.a, y.c, y.id from @Y@ y) d;
select 'P3 run2', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ d.a, d.c, d.id from (select /*+ recompile NO_PARALLEL_SCAN */ distinct y.a, y.c, y.id from @YT@ y) d;
select 'P3 twin', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select d.a, d.c, d.id from (select /*+ recompile */ distinct y.c, y.id, y.a from @Y@ y order by y.c) d;
select 'P3b run1', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select d.a, d.c, d.id from (select /*+ recompile */ distinct y.c, y.id, y.a from @Y@ y order by y.c) d;
select 'P3b run2', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ d.a, d.c, d.id from (select /*+ recompile NO_PARALLEL_SCAN */ distinct y.c, y.id, y.a from @YT@ y order by y.c) d;
select 'P3b twin', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) prm2 from px_res2;

-- P4 GROUP BY of keys and order-free aggregates over a forwarding view; P4b with MEDIAN; P4c with LIMIT (groupby_num)
evaluate 'P4 order-free GROUP BY';
truncate table px_res2;
insert into px_res2 (a, c, id) select g.s, g.c, g.n from (select /*+ recompile */ y.c, sum(y.a) s, count(*) n from @Y@ y group by y.c) g;
select 'P4 run1', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ g.s, g.c, g.n from (select /*+ recompile NO_PARALLEL_SCAN */ y.c, sum(y.a) s, count(*) n from @YT@ y group by y.c) g;
select 'P4 twin', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select g.m, g.c, g.n from (select /*+ recompile */ y.c, median(y.a) m, count(*) n from @Y@ y group by y.c) g;
select 'P4b run1', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ g.m, g.c, g.n from (select /*+ recompile NO_PARALLEL_SCAN */ y.c, median(y.a) m, count(*) n from @YT@ y group by y.c) g;
select 'P4b twin', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select g.m, g.gg, g.n from (select /*+ recompile */ y.g div 100 gg, count(*) n, max(y.a) m from @Y@ y group by y.g div 100 limit 7) g;
select 'P4c run1', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ g.m, g.gg, g.n from (select /*+ recompile NO_PARALLEL_SCAN */ y.g div 100 gg, count(*) n, max(y.a) m from @YT@ y group by y.g div 100 limit 7) g;
select 'P4c twin', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * a) prm2 from px_res2;

-- P5 a view with its own ORDER BY c over a forwarding view: c is promised, the order inside one c is not; P5b with LIMIT
evaluate 'P5 own ORDER BY';
truncate table px_res2;
insert into px_res2 (a, c, id) select w.a, w.c, w.id from (select /*+ recompile NO_MERGE */ y.a, y.c, y.id from @Y@ y order by y.c) w;
select 'P5 run1', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select w.a, w.c, w.id from (select /*+ recompile NO_MERGE */ y.a, y.c, y.id from @Y@ y order by y.c) w;
select 'P5 run2', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ w.a, w.c, w.id from (select /*+ recompile NO_MERGE NO_PARALLEL_SCAN */ y.a, y.c, y.id from @YT@ y order by y.c) w;
select 'P5 twin', count(*), sum(cast(k as bigint) * c) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select w.a, w.c, w.id from (select /*+ recompile NO_MERGE */ y.a, y.c, y.id from @Y@ y order by y.c limit 3000) w;
select 'P5b run1', count(*), sum(c) prm, sum(cast(k as bigint) * c) prm2, sum(id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ w.a, w.c, w.id from (select /*+ recompile NO_MERGE NO_PARALLEL_SCAN */ y.a, y.c, y.id from @YT@ y order by y.c limit 3000) w;
select 'P5b twin', count(*), sum(c) prm, sum(cast(k as bigint) * c) prm2, sum(id) tie from px_res2;

-- P6 UNION ALL with its own ORDER BY over a forwarding view
evaluate 'P6 UNION ALL ORDER BY';
truncate table px_res2;
insert into px_res2 (a, c, id) select u.a, u.c, u.id from (select /*+ recompile */ y.a, y.c, y.id from @Y@ y union all select a, c, id from px_ord where id <= 100 order by 1, 3) u;
select 'P6 run1', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) prm2 from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ NO_PARALLEL_SCAN */ u.a, u.c, u.id from (select /*+ recompile NO_PARALLEL_SCAN */ y.a, y.c, y.id from @YT@ y union all select /*+ NO_PARALLEL_SCAN */ a, c, id from px_ord where id <= 100 order by 1, 3) u;
select 'P6 twin', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) prm2 from px_res2;

-- P7 MEDIAN, PERCENTILE, CUME_DIST and PERCENT_RANK over a forwarding view
evaluate 'P7 sorted aggregates';
select /*+ recompile */ 'P7 run1', median(y.a), percentile_cont(0.3) within group (order by y.a), percentile_disc(0.7) within group (order by y.a), cume_dist(50000) within group (order by y.a), percent_rank(50000) within group (order by y.a) from @Y@ y;
select /*+ recompile NO_PARALLEL_SCAN */ 'P7 twin', median(y.a), percentile_cont(0.3) within group (order by y.a), percentile_disc(0.7) within group (order by y.a), cume_dist(50000) within group (order by y.a), percent_rank(50000) within group (order by y.a) from @YT@ y;

-- P8 ROWNUM over DISTINCT over a forwarding view
evaluate 'P8 ROWNUM over DISTINCT';
select 'P8 run1', count(*), sum(cast(r as bigint) * a) prm from (select /*+ recompile NO_MERGE */ rownum r, d.a from (select distinct y.a, y.id from @Y@ y) d) q;
select 'P8 twin', count(*), sum(cast(r as bigint) * a) prm from (select /*+ recompile NO_MERGE NO_PARALLEL_SCAN */ rownum r, d.a from (select /*+ NO_PARALLEL_SCAN */ distinct y.a, y.id from @YT@ y) d) q;

-- P9 ROWNUM over a hash join whose build input forwards an ordered view; P10 a session variable instead of ROWNUM
evaluate 'P9 ROWNUM over hash join';
select 'P9 run1', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ rownum r, x.a, y.id from @X@ x, @Y@ y where x.id div 4 = y.g) q;
select 'P9 run2', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ rownum r, x.a, y.id from @X@ x, @Y@ y where x.id div 4 = y.g) q;
select 'P9 twin', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ rownum r, x.a, y.id from @X@ x, @YT@ y where x.id div 4 = y.g) q;
evaluate 'P10 session variable over hash join';
set @s = 0;
select 'P10 run1', count(*), sum(cast(rn as bigint) * a) prm, sum(cast(rn as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ (@s := @s + 1) rn, x.a, y.id from @X@ x, @Y@ y where x.id div 4 = y.g) q;
set @s = 0;
select 'P10 twin', count(*), sum(cast(rn as bigint) * a) prm, sum(cast(rn as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ (@s := @s + 1) rn, x.a, y.id from @X@ x, @YT@ y where x.id div 4 = y.g) q;

-- traces of the newly parallel scans (head: the scan of z under y has parallel workers)
evaluate 'T traces';
set trace on;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @X@ x, @Y@ y where x.id div 4 = y.g;
show trace;
insert into px_res2 (a, c, id) select d.a, d.c, d.id from (select /*+ recompile */ distinct y.c, y.id, y.a from @Y@ y order by y.c) d;
show trace;
insert into px_res2 (a, c, id) select g.s, g.c, g.n from (select /*+ recompile */ y.c, sum(y.a) s, count(*) n from @Y@ y group by y.c) g;
show trace;
insert into px_res2 (a, c, id) select w.a, w.c, w.id from (select /*+ recompile NO_MERGE */ y.a, y.c, y.id from @Y@ y order by y.c) w;
show trace;
set trace off;

drop table px_ord, px_key, px_res2;
