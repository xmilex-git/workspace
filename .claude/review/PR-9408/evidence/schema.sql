create table t (id int primary key, k int, i int, b bigint, d double, n numeric(12,2), dt date, s varchar(20), pad varchar(60));
insert into t select rownum, mod(rownum,100), mod(rownum,1000), mod(rownum,1000)*1000, mod(rownum,1000)/4.0, mod(rownum,1000)/8.0, date'2024-01-01'+mod(rownum,1000), 's'||lpad(mod(rownum,1000),4,'0'), md5(rownum) from table({0,1,2,3,4,5,6,7,8,9}) a(x), table({0,1,2,3,4,5,6,7,8,9}) b(x), table({0,1,2,3,4,5,6,7,8,9}) c(x), table({0,1,2,3,4,5,6,7,8,9}) d(x), table({0,1,2,3,4,5,6,7,8,9}) e(x), table({0,1}) f(x);
create index t_i on t (i);
create table tnull as select * from t where id <= 20000;
update tnull set i = null, n = null;
create table big as select t.id + 200000*(g.x) id, t.k, t.i, t.b, t.n, t.pad from t, table({0,1,2,3,4,5,6,7}) g(x);
update statistics on all classes;
