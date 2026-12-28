select count(*), sum(a) from (select /*+ no_merge ordered use_nl */ pq.a, y.b from pq, pq y where pq.a = y.a and pq.b < 50) s;
