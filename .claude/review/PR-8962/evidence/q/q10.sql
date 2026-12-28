select count(*), sum(a) from (select /*+ ordered use_nl */ x.a from pt x, pt y where x.a = y.a and x.b < 100 union all select /*+ ordered use_nl */ x.a from pq x, pq y where x.a = y.a) s;
