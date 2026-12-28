select count(*) from t1 where not exists (select 1 from pt where pt.a = t1.a + 5);
