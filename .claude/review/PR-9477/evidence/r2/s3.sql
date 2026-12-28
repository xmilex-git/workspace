-- early return: which column is SET, multi-column key with one column SET, NULL key, no-PK child, ON UPDATE column in a foreign key, trigger, MERGE, ODKU, partition move
create table p(id int primary key); insert into p values(1),(2),(3);
create table p2(a int, b int, primary key(a,b)); insert into p2 values(1,1),(1,2),(2,2);
create table pd(d datetime primary key); insert into pd values(datetime'2020-01-01 00:00:00');
create table nopk(pid int, z int, constraint nf foreign key(pid) references p(id));
insert into nopk values(1,0),(null,0);
update nopk set z=1;
update nopk set pid=9 where pid=1;
update nopk set pid=9 where pid is null;
update nopk set pid=2 where pid is null;
create table m(id int primary key, a int, b int, z int, constraint mf foreign key(a,b) references p2(a,b));
insert into m values(1,1,1,0),(2,null,7,0);
update m set z=5;
update m set b=9 where id=1;
update m set b=2 where id=1;
update m set a=1 where id=2;
update m set a=1, b=1 where id=2;
update m set a=null where id=2;
update m set id=id+10;
select 'm', id, a, b, z from m order by id;
-- ON UPDATE CURRENT_DATETIME on a foreign key column: the statement does not name it
create table ou(id int primary key, z int, d datetime default null on update current_datetime, constraint ouf foreign key(d) references pd(d));
insert into ou(id,z) values(1,0);
update ou set z=1 where id=1;
select 'ou', id, z, d is null from ou;
insert into ou(id,z) values(1,0) on duplicate key update z=2;
create table src(id int, z int); insert into src values(1,7);
merge into ou using src on (ou.id=src.id) when matched then update set ou.z=src.z;
select 'ou', id, z, d is null from ou;
-- a trigger changes the key of the same row and of another table
create table tc(id int primary key, pid int, z int, constraint tcf foreign key(pid) references p(id));
insert into tc values(1,1,0),(2,2,0);
create trigger tg before update on tc if new.z=9 execute update nopk set pid=77;
update tc set z=9 where id=1;
update tc set z=8 where id=1;
drop trigger tg;
create trigger tg after update on tc if obj.z=9 execute update tc set pid=77, z=0 where id=obj.id;
update tc set z=9 where id=1;
drop trigger tg;
select 'tc', id, pid, z from tc order by id;
-- MERGE and ODKU: key SET, other column SET
delete from src; insert into src values(1,55),(2,3);
merge into tc using src on (tc.id=src.id) when matched then update set tc.z=src.z;
merge into tc using src on (tc.id=src.id) when matched then update set tc.pid=src.z;
insert into tc values(1,1,1) on duplicate key update z=z+1;
insert into tc values(1,1,1) on duplicate key update pid=66;
insert into tc values(1,66,1) on duplicate key update z=z+1;
select 'tc', id, pid, z from tc order by id;
-- partition move by a column that is in no key of a reference
create table pc(id int, k int, pid int, z int, primary key(id,k), constraint pcf foreign key(pid) references p(id))
 partition by range(k) (partition a values less than(10), partition b values less than maxvalue);
insert into pc values(1,1,1,0),(2,2,null,0);
update pc set z=1;
update pc set k=k+20;
update pc set k=k-20, pid=88 where id=1;
update pc set pid=3 where id=2;
select 'pc', id, k, pid, z from pc order by id;
create table pz(id int, k int not null, pid int, constraint pzf foreign key(pid) references p(id))
 partition by range(k) (partition a values less than(10), partition b values less than maxvalue);
insert into pz values(1,1,1); update pz set k=30; update pz set k=2, pid=88; select 'pz', id, k, pid from pz;
-- self reference: only the primary key is SET; two keys
create table s(id int primary key, up int, z int, constraint sf foreign key(up) references s(id));
insert into s values(1,null,0); update s set up=1; update s set z=3; update s set id=5; update s set id=6, up=6; select 's', id, up, z from s;
create table s2(a int, b int, ua int, ub int, z int, primary key(a,b), constraint s2f foreign key(ua,ub) references s2(a,b));
insert into s2 values(1,1,null,null,0); update s2 set ua=1, ub=1; update s2 set b=2; update s2 set z=9; update s2 set b=2, ub=2; select 's2', a,b,ua,ub,z from s2;
-- multi-table UPDATE
update nopk n, tc t set n.z=4, t.z=4 where n.pid=t.pid;
update nopk n, tc t set n.pid=44, t.z=4 where n.pid=t.pid;
select 'nopk', pid, z from nopk order by pid;
-- view, updatable
create view v as select id, pid, z from tc; update v set z=1; update v set pid=33;
