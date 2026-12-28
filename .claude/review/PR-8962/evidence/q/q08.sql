select /*+ ordered use_nl */ count(*), sum(x.b + y.b) from pt x, pt y where x.a = y.a;
