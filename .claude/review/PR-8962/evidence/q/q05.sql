select /*+ ordered use_nl */ count(*), sum(pt.a) from pt, c1 where pt.b = c1.b;
