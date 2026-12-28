select /*+ ordered use_nl */ count(*), sum(t2.b) from t1, t2 where t1.a = t2.a;
