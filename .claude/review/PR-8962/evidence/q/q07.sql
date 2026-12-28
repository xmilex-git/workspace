select /*+ ordered use_nl */ count(*), sum(pq.a) from pq, c1 where pq.b = c1.b;
