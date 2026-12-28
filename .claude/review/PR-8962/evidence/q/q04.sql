select count(*), sum(a) from (select /*+ no_merge ordered use_nl */ pt.a from pt, c1 where pt.b = c1.b) s;
