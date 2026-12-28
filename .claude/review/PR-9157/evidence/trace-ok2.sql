set trace on;
select /*+ parallel(2) */ count(*), sum(d.v) from o27205 o, (select /*+ use_hash */ a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d where o.k <= 60 using index ix_o27205(+);
show trace;
select /*+ parallel(2) */ count(*), sum(d.v) from o27205 o, (select /*+ use_hash */ a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d where o.k <= 60 using index ix_o27205(+);
show trace;
