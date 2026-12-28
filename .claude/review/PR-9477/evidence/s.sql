-- plain foreign key, single and multi column, UPDATE of child / unrelated column / NULL
create table p(id int primary key, v int);
create table p2(a int, b varchar(10), primary key(a,b));
insert into p values(1,1),(2,2),(3,3);
insert into p2 values(1,'x'),(2,'y');
create table c(id int primary key, pid int, a int, b varchar(10), z int, index iz(z),
  constraint fk1 foreign key(pid) references p(id), constraint fk2 foreign key(a,b) references p2(a,b));
insert into c values(1,1,1,'x',0),(2,null,null,'q',0);
insert into c values(3,9,1,'x',0);
insert into c values(3,1,1,'y',0);
update c set pid=8 where id=1;
update c set z=z+1;
update c set a=2 where id=1;
update c set pid=null where id=1;
insert into c select 100+id, id, null, null, 0 from p;
insert into c select 200+id, id+2, null, null, 0 from p;
select 'c', count(*), sum(cast(id as numeric(38,0))), sum(cast(pid as numeric(38,0))), sum(z) from c;
-- no foreign key: only pk, no index at all, function index, filter index, unique
create table n0(a int, b int);
create table n1(a int primary key, b int, c varchar(20));
create index f1 on n1(upper(c));
create index f2 on n1(b) where b > 5;
insert into n0 values(1,1),(2,2);
insert into n1 values(1,1,'a'),(2,7,'b');
insert into n1 values(1,1,'dup');
update n0 set b=b+1;
update n1 set a=a+10, b=b+5;
select 'n', (select sum(b) from n0), (select sum(a*100+b) from n1);
-- self reference
create table s(id int primary key, up int, constraint fks foreign key(up) references s(id));
insert into s values(1,1);
insert into s values(2,1),(3,2);
insert into s values(4,5);
insert into s values(5,6),(6,5);
update s set id=10 where id=3;
update s set id=11, up=11 where id=10;
update s set id=12 where id=1;
update s set up=77 where id=2;
select 's', id, up from s order by id;
-- partitioned child, partitioned parent, partition move on UPDATE
create table pp(id int primary key) partition by hash(id) partitions 4;
insert into pp select rownum from db_class limit 20;
create table pc(id int, k int, pid int, primary key(id,k), constraint fkpc foreign key(pid) references pp(id))
 partition by range(k) (partition a values less than(10), partition b values less than(20), partition c values less than maxvalue);
insert into pc values(1,1,1),(2,11,2),(3,30,3);
insert into pc values(4,1,900);
insert into pc values(4,12,900);
update pc set k=k+10;
update pc set k=k+10, pid=901 where id=1;
update pc set pid=20 where id=2;
insert into pc partition(a) values(9,2,555);
insert into pc partition(a) values(9,2,5);
alter table pc add partition(partition d values less than maxvalue);
alter table pc reorganize partition c into (partition c values less than(40), partition d values less than maxvalue);
insert into pc values(10,50,999);
insert into pc values(10,50,9);
alter table pc promote partition d;
select 'pc', count(*), sum(id*1000+k), sum(pid) from pc;
-- MERGE
create table src(id int, pid int);
insert into src values(1,2),(50,3),(51,99);
merge into c using src on (c.id=src.id) when matched then update set c.pid=src.pid when not matched then insert(id,pid) values(src.id,src.pid);
delete from src where id=51;
merge into c using src on (c.id=src.id) when matched then update set c.pid=src.pid when not matched then insert(id,pid) values(src.id,src.pid);
update src set pid=98 where id=1;
merge into c using src on (c.id=src.id) when matched then update set c.pid=src.pid when not matched then insert(id,pid) values(src.id,src.pid);
select 'm', id, pid from c where id in (1,50,51) order by id;
-- ON DUPLICATE KEY UPDATE and REPLACE
insert into c(id,pid) values(1,1) on duplicate key update pid=3;
insert into c(id,pid) values(1,1) on duplicate key update pid=97;
insert into c(id,pid) values(60,97) on duplicate key update pid=1;
replace into c(id,pid) values(1,2);
replace into c(id,pid) values(1,96);
select 'o', id, pid from c where id in (1,60) order by id;
-- trigger writes a foreign key table and a table with none
create table tl(a int);
create trigger t1 after insert on n0 execute insert into c(id,pid) values(obj.a, obj.b);
create trigger t2 before update on c execute insert into tl values(new.id);
insert into n0 values(500,1);
insert into n0 values(501,95);
update c set z=5 where id=500;
update c set pid=94 where id=500;
select 't', (select count(*) from n0), (select count(*) from tl), (select pid from c where id=500);
drop trigger t1; drop trigger t2;
-- cascade / set null: the child UPDATE and DELETE that a parent change makes
create table k(id int primary key, pid int, constraint fkk foreign key(pid) references p(id) on delete set null on update restrict);
insert into k values(1,3),(2,2);
delete from c where pid=3;
delete from p where id=3;
delete from p where id=2;
select 'k', id, pid from k order by id;
-- foreign key added and dropped by DDL, seen by the next row
create table d(id int primary key, pid int);
insert into d values(1,93);
alter table d add constraint fkd foreign key(pid) references p(id);
delete from d;
alter table d add constraint fkd foreign key(pid) references p(id);
insert into d values(1,93);
insert into d values(1,1);
alter table d drop foreign key fkd;
insert into d values(2,93);
truncate table d;
alter table d add constraint fkd foreign key(pid) references p(id);
update d set pid=92;
insert into d values(3,92);
-- OID reuse / inheritance
create table sup(id int primary key, pid int, constraint fksup foreign key(pid) references p(id));
create table sub under sup(q int);
insert into sub values(1,91,1);
insert into sub values(1,1,1);
select 'sub', count(*) from all sup;
-- prepared statement, session cached plan over DDL
prepare q from 'insert into d values(?,?)';
execute q using 10, 1;
execute q using 11, 90;
alter table d drop foreign key fkd;
execute q using 11, 90;
select 'd', id, pid from d order by id;
