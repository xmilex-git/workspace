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
insert into outer_big values (100001, null), (100002, null);
evaluate 'Case 13: EXISTS on the range inner and NOT EXISTS on the list inner in one query, rows per k; result = parallel(0), trace = semi join and anti join';
-- the scan chain has two partitioned inners, and a worker has to walk the partitions of both:
-- k = 2 to 5 match in the later partitions of part_inner_r, and k = 4 in the last one of part_list
select /*+ USE_NL */ o.k, count(*) from outer_big o where exists (select 1 from part_inner_r s where s.k = o.k) and not exists (select 1 from part_list l where l.k = o.k) group by o.k order by o.k;
select /*+ USE_NL parallel(0) */ o.k, count(*) from outer_big o where exists (select 1 from part_inner_r s where s.k = o.k) and not exists (select 1 from part_list l where l.k = o.k) group by o.k order by o.k;
drop table outer_big, part_inner, part_inner_r, part_gap, part_list;
