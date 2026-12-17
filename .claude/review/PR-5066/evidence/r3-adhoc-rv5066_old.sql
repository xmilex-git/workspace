drop table if exists outer_big, part_inner, part_inner_r, part_gap, part_list;

create table part_inner (a int, k int, primary key (k, a)) partition by hash (k) partitions 4;
insert into part_inner select rownum, mod (rownum, 6) from db_class a, db_class b limit 50;

create table part_inner_r (a int, k int, primary key (k, a))
partition by range (k) (partition pl values less than (2), partition pm values less than (4), partition ph values less than maxvalue);
insert into part_inner_r select a, k from part_inner;

-- k = 3 and 5 only: the first partition pa is empty
create table part_gap (a int, k int, primary key (k, a))
partition by range (k) (partition pa values less than (2), partition pb values less than (4), partition pc values less than maxvalue);
insert into part_gap select a, k from part_inner where k in (3, 5);

-- k = 1 and 4 only: the middle partition lb is empty
create table part_list (a int, k int, primary key (k, a))
partition by list (k) (partition la values in (0, 1), partition lb values in (2, 3), partition lc values in (4, 5));
insert into part_list select a, k from part_inner where k in (1, 4);

-- 100,000 rows of about 20 bytes: 221 heap pages, past the parallel heap scan threshold of 32 pages under CTP (test_mode), so that the scan of outer_big runs in parallel
create table outer_big (a int primary key, k int);
insert into outer_big select rownum, mod (rownum, 6) from db_class a, db_class b, db_class c, db_class d limit 100000;

update statistics on outer_big, part_inner, part_inner_r, part_gap, part_list with fullscan;
select /*+ USE_NL */ count(*) from outer_big o where exists (select 1 from part_inner_r s where s.k = o.k);
select /*+ USE_NL */ count(*) from outer_big o where not exists (select 1 from part_inner_r s where s.k = o.k);
set trace on;
select /*+ recompile USE_NL */ count(*) from outer_big o where exists (select 1 from part_inner_r s where s.k = o.k);
show trace;
select /*+ recompile USE_NL */ count(*) from outer_big o where not exists (select 1 from part_inner_r s where s.k = o.k);
show trace;
set trace off;
insert into outer_big values (100001, null), (100002, null);
-- leave the inner past its last probed partition with trace on
set trace on;
select /*+ USE_NL */ count(*) from outer_big o where exists (select 1 from part_inner_r s where s.k = o.k);
show trace;
select /*+ USE_NL */ count(*) from outer_big o where not exists (select 1 from part_inner_r s where s.k = o.k);
show trace;
set trace off;
drop table outer_big, part_inner, part_inner_r, part_gap, part_list;
