-- Q1 Hamkua repro: subquery reads only the outer block, a.c2 read outside it
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 > a.c1) + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1) as v from t1 a order by a.c2;
-- Q2 subquery reads the block, a.c2 outside it (deferred on head)
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 > b.c2 - 100) + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1) as v from t1 a order by a.c2;
-- Q3 one subquery of the outer block only, one of the block, a.c2
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 > a.c1) + (select count(*) from t3 d where d.c1 > b.c2 - 200) + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1) as v from t1 a order by a.c2;
-- Q4 subquery reads the outer block, its nested subquery reads the block
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 > a.c1 and exists (select 1 from t3 e where e.c1 < b.c2)) + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1) as v from t1 a order by a.c2;
-- Q5 UNION subquery reads the block
select a.c1, a.c2, (select (select max(c.c1) from t3 c where c.c1 < b.c2 union select -1 from db_root where 1 = 0) + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1) as v from t1 a order by a.c2;
-- Q6 join block, subquery reads the second table, a.c2 outside
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 > b2.x) + a.c2 from t2 b, t4 b2 where b.c1 = a.c1 and b2.id = b.c1 order by b.c2, b2.x limit 1) as v from t1 a order by a.c2;
-- Q7 offset, two subqueries of the block, outer column inside and outside
select a.c1, a.c2, (select (select count(*) from t3 c where c.c1 < b.c2 and c.c1 > a.c1) * 1000 + a.c2 from t2 b where b.c1 = a.c1 order by b.c2 limit 1, 1) as v from t1 a order by a.c2;
-- Q8 top-level: subquery of the block (JIRA shape)
select a.id, a.v, (select count(*) from sb b where b.a_id = a.id) as cnt from sa a order by a.v desc, a.id limit 5;
-- Q9 so as outer, sa as the sort block, item = outer-only subquery + a.v
select o.id, (select (select count(*) from sb c where c.a_id > o.k * 500) + a.v from sa a where a.k = o.k order by a.v desc, a.id limit 1) as w from so o order by o.id;
-- Q10 Case-17-like with mixed key: o.c2 read outside, subquery reads block
select o.id, (select (select count(*) from sb c where c.a_id = a.id) + o.c2 from sa a where a.k = o.k order by a.v desc, a.id limit 1) as w from so o order by o.id;
