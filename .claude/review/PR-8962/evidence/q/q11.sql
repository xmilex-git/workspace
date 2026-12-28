select count(*) from t1 where exists (select 1 from pt where pt.a = t1.a and pt.b = t1.b);
