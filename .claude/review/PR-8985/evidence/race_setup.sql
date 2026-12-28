drop table if exists t1;
drop table if exists t2;
drop table if exists big;
create table t1 (c1 int);
create table t2 (c2 int);
create table big (x int);
insert into t1 select rownum from db_class a, db_class b limit 8;
insert into t2 select rownum from db_class a, db_class b limit 500;
insert into big select rownum from db_class a, db_class b, db_class c limit 4000;
