select count(*), sum(a) from (select /*+ no_merge ordered use_nl */ pq.a from pq, c1 where pq.b = c1.b) s;
