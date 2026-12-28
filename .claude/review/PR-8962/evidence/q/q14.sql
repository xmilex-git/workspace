select /*+ ordered use_nl */ count(*), sum(t2.b) from t1, c1, t2 where t1.b = c1.b and t1.a = t2.a and c1.b < 10;
