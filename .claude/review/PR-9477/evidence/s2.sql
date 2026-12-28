-- self reference through a partitioned table: only the primary key is SET
create table sp(id int primary key, up int, constraint fksp foreign key(up) references sp(id)) partition by hash(id) partitions 3;
insert into sp values(1,1);
insert into sp values(2,1),(3,null);
update sp set id=7 where id=1;
update sp set id=8 where id=3;
update sp set id=9, up=9 where id=8;
update sp set id=10 where id=9;
update sp set up=null where id=2;
update sp set id=11 where id=1;
select id, up from sp order by id;
create table s3(id int primary key, up int, z int, constraint fks3 foreign key(up) references s3(id));
insert into s3 values(1,1,0);
update s3 set id=2 where id=1;
update s3 set id=2, up=2 where id=1;
update s3 set z=1;
update s3 set id=id;
update s3 set up=up;
select * from s3;
