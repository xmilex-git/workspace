-- JIRA CBRD-28435 repro as written
drop table if exists pw;
drop table if exists pz;
drop table if exists td;
create table pz (a int, b int) dont_reuse_oid;
insert into pz values (1,1),(3,2),(4,NULL),(NULL,5);
create table pw (a int, b int, r pz);
insert into pw (a,b) values (1,3),(3,3),(5,1);
update pw set r = (select pz from pz where a = 1) where a = 1;
update pw set r = (select pz from pz where a = 3) where a = 5;
create table td (a int, b int);
insert into td values (2,1),(3,5),(7,7);
update statistics on all classes with fullscan;
evaluate 'Q1';
--@queryplan
select pw.a, pw.r.b from pw where not exists (select 1 from td where td.a = pw.a) order by 1;
evaluate 'Q2';
select pw.a, pw.r.b from pw anti join td on td.a = pw.a order by 1;
evaluate 'Q3';
select pw.a, pw.r.b from pw anti join td on td.a = pw.a where pw.r.b is null order by 1;
evaluate 'control LEFT JOIN IS NULL';
select pw.a, pw.r.b from pw left join td on td.a = pw.a where td.a is null order by 1;
evaluate 'control NO_UNNEST';
select pw.a, pw.r.b from pw where not exists (select /*+ no_unnest */ 1 from td where td.a = pw.a) order by 1;
drop table pw;
drop table pz;
drop table td;
