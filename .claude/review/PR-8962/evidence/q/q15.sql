select /*+ ordered use_nl */ count(*), sum(pt.a) from t1, c1, pt where t1.b = c1.b and c1.b < 5 and pt.b = c1.b and pt.a < 30;
