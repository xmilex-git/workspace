set @z=0;
select a, max(@z := @z+1+0*a) from t where a in (1,2) group by a order by a;
select @z;
set @z=0;
select a, max(@z := @z+1+0*a) from t where a in (1,2) group by a;
set @z=0;
select a, max(@z := @z+1+0*a) from t ignore index (i_abc) where a in (1,2) group by a order by a;
drop variable @z;
