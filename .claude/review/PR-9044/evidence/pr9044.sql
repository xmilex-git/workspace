-- review-only probes for PR 9044: twin pairs (path query, then the same query on the flattened table)
drop table if exists pwx;
drop table if exists pw;
drop table if exists pz;
drop table if exists td;
drop table if exists ti;
drop table if exists pu;
drop table if exists tq;
drop table if exists tqx;
drop table if exists pwb;
drop table if exists pwbx;
drop table if exists tib;
create table pz (a int, b int) dont_reuse_oid;
insert into pz values (1,1),(3,2),(4,NULL),(NULL,5),(6,6),(8,8);
create table pw (a int, b int, r pz);
insert into pw (a,b) values (1,3),(2,2),(3,3),(4,4),(5,1),(6,6),(7,7),(8,8),(9,9),(NULL,0);
update pw set r = (select pz from pz where a = 1) where a = 1;
update pw set r = (select pz from pz where a = 6) where a = 2;
update pw set r = (select pz from pz where a = 8) where a = 3;
update pw set r = (select pz from pz where a = 4) where a = 4;
update pw set r = (select pz from pz where a = 3) where a = 5;
update pw set r = (select pz from pz where b = 5) where a = 7;
update pw set r = (select pz from pz where a = 6) where a = 8;
update pw set r = (select pz from pz where a = 3) where a is null;
create table pwx (a int, b int, ra int, rb int);
insert into pwx select a, b, r.a, r.b from pw;
create table td (a int, b int);
insert into td values (2,1),(3,5),(7,7),(3,9),(NULL,1);
create table ti (a int, b int);
insert into ti values (2,1),(3,5),(7,7),(3,9),(NULL,1);
create index i_ti_a on ti(a);
create table pu (a int, b int);
insert into pu values (1,1),(2,2),(3,3),(5,5),(8,8),(9,9);
create table tq (a int, r pz);
insert into tq (a) values (1),(5),(6);
update tq set r = (select pz from pz where a = 1) where a = 1;
update tq set r = (select pz from pz where a = 3) where a = 5;
create table tqx (a int, rb int);
insert into tqx select a, r.b from tq;
update statistics on all classes with fullscan;

evaluate 'P1 select-list subquery correlated on the path';
--@queryplan
select pw.a, (select count(*) from td t2 where t2.b = pw.r.b) c from pw anti join td on td.a = pw.a order by 1, 2;
select pw.a, (select count(*) from td t2 where t2.b = pw.rb) c from pwx pw anti join td on td.a = pw.a order by 1, 2;

evaluate 'P2 WHERE path IN subquery';
--@queryplan
select pw.a, pw.r.b from pw anti join td on td.a = pw.a where pw.r.b in (select b from pu) order by 1, 2;
select pw.a, pw.rb from pwx pw anti join td on td.a = pw.a where pw.rb in (select b from pu) order by 1, 2;

evaluate 'P3 NOT EXISTS correlated on the outer path';
--@queryplan
select pw.a, pw.r.b from pw where not exists (select 1 from td where td.a = pw.r.b) order by 1, 2;
select pw.a, pw.rb from pwx pw where not exists (select 1 from td where td.a = pw.rb) order by 1, 2;

evaluate 'P4 NOT EXISTS with a path of the inner table';
--@queryplan
select pw.a, pw.r.b from pw where not exists (select 1 from tq where tq.a = pw.a and tq.r.b = 1) order by 1, 2;
select pw.a, pw.rb from pwx pw where not exists (select 1 from tqx tq where tq.a = pw.a and tq.rb = 1) order by 1, 2;

evaluate 'P5 ANTI followed by an inner join';
--@queryplan
select /*+ ordered */ pw.a, pw.r.b, pu.b from pw anti join td on td.a = pw.a join pu on pu.a = pw.a order by 1, 2, 3;
select /*+ ordered */ pw.a, pw.rb, pu.b from pwx pw anti join td on td.a = pw.a join pu on pu.a = pw.a order by 1, 2, 3;

evaluate 'P6 two ANTI joins in a row';
--@queryplan
select /*+ ordered */ pw.a, pw.r.b from pw anti join td on td.a = pw.a anti join pu on pu.a = pw.a where pw.r.b is not null order by 1, 2;
select /*+ ordered */ pw.a, pw.rb from pwx pw anti join td on td.a = pw.a anti join pu on pu.a = pw.a where pw.rb is not null order by 1, 2;

evaluate 'P7 NOT IN';
--@queryplan
select pw.a, pw.r.b from pw where pw.a not in (select a from td where a is not null) order by 1, 2;
select pw.a, pw.rb from pwx pw where pw.a not in (select a from td where a is not null) order by 1, 2;

evaluate 'P8 LIMIT and ORDER BY on the path';
select pw.a, pw.r.b from pw anti join td on td.a = pw.a order by pw.r.b desc, pw.a limit 2;
select pw.a, pw.rb from pwx pw anti join td on td.a = pw.a order by pw.rb desc, pw.a limit 2;

evaluate 'P9 path in a CASE of the select list and in a WHERE OR with a subquery';
select pw.a, case when pw.r.b > 1 then 'big' else 'small' end k from pw anti join td on td.a = pw.a where pw.r.a is null or exists (select 1 from pu where pu.b = pw.r.b) order by 1, 2;
select pw.a, case when pw.rb > 1 then 'big' else 'small' end k from pwx pw anti join td on td.a = pw.a where pw.ra is null or exists (select 1 from pu where pu.b = pw.rb) order by 1, 2;

evaluate 'P10 200000 outer rows, index inner (NL batch) and a heap inner, aggregates';
create table pwb (a int, b int, r pz);
insert into pwb (a, b) select rownum, mod(rownum, 7) from db_class c1, db_class c2, db_class c3 limit 200000;
update pwb set r = (select pz from pz where a = 1) where mod(a, 5) = 0;
update pwb set r = (select pz from pz where a = 3) where mod(a, 5) = 1;
update pwb set r = (select pz from pz where a = 4) where mod(a, 5) = 2;
update pwb set r = (select pz from pz where a = 8) where mod(a, 5) = 3;
create table pwbx (a int, b int, rb int);
insert into pwbx select a, b, r.b from pwb;
create table tib (a int, b int);
insert into tib select a, b from pwbx where mod(a, 3) = 0;
create index i_tib_a on tib(a);
update statistics on all classes with fullscan;
--@queryplan
select count(*), count(pw.r.b), sum(pw.r.b), sum(pw.a) from pwb pw anti join tib on tib.a = pw.a;
select count(*), count(pw.rb), sum(pw.rb), sum(pw.a) from pwbx pw anti join tib on tib.a = pw.a;
select count(*), sum(pw.r.b), sum(pw.a) from pwb pw anti join tib on tib.a = pw.a where pw.r.b > 1;
select count(*), sum(pw.rb), sum(pw.a) from pwbx pw anti join tib on tib.a = pw.a where pw.rb > 1;
--@queryplan
select /*+ use_nl no_index_ss full(tib) */ count(*), sum(pw.r.b), sum(pw.a) from pwb pw where not exists (select 1 from td where td.a = mod(pw.a, 10)) and pw.r.b is not null;
select count(*), sum(pw.rb), sum(pw.a) from pwbx pw where not exists (select 1 from td where td.a = mod(pw.a, 10)) and pw.rb is not null;

evaluate 'P11 parallel hint on the big outer: trace shows whether workers ran';
set trace on;
select /*+ parallel(4) */ count(*), sum(pw.r.b), sum(pw.a) from pwb pw anti join tib on tib.a = pw.a where pw.r.b > 1;
show trace;
set trace off;

drop table pwbx;
drop table pwb;
drop table tib;
drop table tqx;
drop table tq;
drop table pwx;
drop table pw;
drop table pz;
drop table td;
drop table ti;
drop table pu;
