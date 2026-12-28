select count(*), sum(a), sum(dl) from (select /*+ no_merge ordered use_nl */ t1.a, length(c1.d) dl from t1, c1 where t1.b = c1.b) s;
