create table pt (a int, b int, c varchar(100)) partition by range (a) (partition p0 values less than (10), partition p1 values less than (10000), partition p2 values less than maxvalue);
insert into pt select rownum, rownum % 300, md5(rownum) || md5(rownum + 2) from db_class x, db_class y, db_class z where rownum <= 20000;
create index i_pt_a on pt (a);
update statistics on pt;
commit;
