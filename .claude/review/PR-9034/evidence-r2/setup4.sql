drop table if exists t;
create table t (k int, v int);
commit;
select count(*) from db_histogram where class_name = 't';
