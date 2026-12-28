select count(*), sum(a), sum(b) from (select /*+ no_merge ordered use_nl */ x.a, y.b from pt x, pt y where x.a = y.a) s;
