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


-- Q1 the ordered x (20000 rows) probes, the build input y forwards an ordered view and keeps 5000 rows
evaluate 'Q1 build from a forwarding view under INSERT';
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g;
select 'Q1 run1', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g;
select 'Q1 run2', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;
truncate table px_res2;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ x.a, x.c, y.id from @XL@ x, @YST@ y where x.id div 4 = y.g;
select 'Q1 twin', count(*), sum(cast(k as bigint) * a) prm, sum(cast(k as bigint) * id) tie from px_res2;

evaluate 'Q2 ROWNUM over the same join';
select 'Q2 run1', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ rownum r, x.a, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g) q;
select 'Q2 run2', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ rownum r, x.a, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g) q;
select 'Q2 twin', count(*), sum(cast(r as bigint) * a) prm, sum(cast(r as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ rownum r, x.a, y.id from @XL@ x, @YST@ y where x.id div 4 = y.g) q;

evaluate 'Q3 a session variable over the same join';
set @s = 0;
select 'Q3 run1', count(*), sum(cast(rn as bigint) * a) prm, sum(cast(rn as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) */ (@s := @s + 1) rn, x.a, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g) q;
set @s = 0;
select 'Q3 twin', count(*), sum(cast(rn as bigint) * a) prm, sum(cast(rn as bigint) * id) tie from (select /*+ recompile NO_MERGE ORDERED USE_HASH(y) NO_PARALLEL_SCAN */ (@s := @s + 1) rn, x.a, y.id from @XL@ x, @YST@ y where x.id div 4 = y.g) q;

evaluate 'T trace of Q1';
set trace on;
insert into px_res2 (a, c, id) select /*+ recompile ORDERED USE_HASH(y) */ x.a, x.c, y.id from @XL@ x, @YS@ y where x.id div 4 = y.g;
show trace;
set trace off;

drop table px_ord, px_key, px_res2;
