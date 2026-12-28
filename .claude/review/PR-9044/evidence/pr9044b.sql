-- review-only probes for PR 9044, big outer: NL batch on an index inner, heap inner, parallel hint
drop table if exists pwbx;
drop table if exists pwb;
drop table if exists pz;
drop table if exists tib;
drop table if exists td;
create table pz (a int, b int) dont_reuse_oid;
insert into pz values (1,1),(3,2),(4,NULL),(NULL,5),(6,6),(8,8);
create table td (a int, b int);
insert into td values (2,1),(3,5),(7,7),(3,9),(NULL,1);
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

evaluate 'B1 index inner, NL';
--@queryplan
select /*+ use_nl */ count(*), count(pw.r.b), sum(cast(pw.r.b as bigint)), sum(cast(pw.a as bigint)) from pwb pw anti join tib on tib.a = pw.a;
select /*+ use_nl */ count(*), count(pw.rb), sum(cast(pw.rb as bigint)), sum(cast(pw.a as bigint)) from pwbx pw anti join tib on tib.a = pw.a;
select /*+ use_nl */ count(*), sum(cast(pw.r.b as bigint)), sum(cast(pw.a as bigint)) from pwb pw anti join tib on tib.a = pw.a where pw.r.b > 1;
select /*+ use_nl */ count(*), sum(cast(pw.rb as bigint)), sum(cast(pw.a as bigint)) from pwbx pw anti join tib on tib.a = pw.a where pw.rb > 1;

evaluate 'B2 heap inner, NOT EXISTS';
--@queryplan
select /*+ use_nl */ count(*), sum(cast(pw.r.b as bigint)), sum(cast(pw.a as bigint)) from pwb pw where not exists (select 1 from td where td.a = mod(pw.a, 10)) and pw.r.b is not null;
select /*+ use_nl */ count(*), sum(cast(pw.rb as bigint)), sum(cast(pw.a as bigint)) from pwbx pw where not exists (select 1 from td where td.a = mod(pw.a, 10)) and pw.rb is not null;

evaluate 'B3 parallel hint, NL anti with the fetch over it';
set trace on;
select /*+ parallel(4) use_nl */ count(*), sum(cast(pw.r.b as bigint)), sum(cast(pw.a as bigint)) from pwb pw anti join tib on tib.a = pw.a where pw.r.b > 1;
show trace;
select /*+ parallel(4) use_nl */ count(*), sum(cast(pw.rb as bigint)), sum(cast(pw.a as bigint)) from pwbx pw anti join tib on tib.a = pw.a where pw.rb > 1;
show trace;
set trace off;

drop table pwbx;
drop table pwb;
drop table pz;
drop table tib;
drop table td;
