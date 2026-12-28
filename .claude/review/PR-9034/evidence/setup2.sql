drop table if exists t;
create table t (k int, v int);
insert into t select 1, rownum from db_class a, db_class b limit 2000;
insert into t select 2, rownum from db_class a limit 20;
commit;
update statistics on t with fullscan;
truncate t;
commit;
select attr_name from db_histogram where class_name = 't';
