select /*+ use_hash */ count(*), sum(c1.b) from t1, c1 where t1.b = c1.b;
