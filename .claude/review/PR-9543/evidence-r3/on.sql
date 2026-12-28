create table t_name (v int, w int); insert into t_name values (1, 10), (2, 20);
select '@@ON, left outer join';
set @x=0;
select %H t_loose.a, max(w) from t_loose left outer join t_name on v = t_loose.a and (@x := @x+1+0*t_loose.a) > 1500 where t_loose.a in (1,2) group by t_loose.a order by t_loose.a;
drop table t_name;
