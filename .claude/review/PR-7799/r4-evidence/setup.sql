drop table if exists ta, tb;
create table ta (id int primary key, k int not null, bid int not null);
create index idx_k on ta (k);
create table tb (id int primary key, x varchar(40));
insert into tb select rownum, md5(rownum) from db_class c1, db_class c2 limit 2000;
insert into ta select rownum, rownum / 4, mod(rownum * 7, 2000) + 1 from db_class c1, db_class c2, db_class c3 limit 200000;
update statistics on ta, tb with fullscan;
commit;
