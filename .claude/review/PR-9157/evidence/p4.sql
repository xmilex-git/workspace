set trace on;
select /*+ recompile parallel(4) */ count(*), sum(d.v)
  from o27205 o, (select /*+ use_hash */ a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(4) */ count(*)
  from o27205 o
 where o.k <= 300
   and (select count(*)
          from (select /*+ use_hash no_merge */ a.v, a.k2 from i27205 a, t27205 b
                 where b.v = a.g + 1 and a.k2 <= 300) x
         where x.k2 = o.k) > 0;
show trace;
select /*+ recompile parallel(4) */ count(*), sum(d.c)
  from o27205 o, (select count(*) c from (select /*+ use_hash no_merge */ a.v, a.k2 from i27205 a, t27205 b
                   where b.v = a.g + 1 and a.k2 <= 300) x where x.k2 = o.k) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(4) */ count(*), sum(d.v)
  from o27205 o, (select a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(4) */ count(*), sum(d.v)
  from o27205 o, (select /*+ use_hash parallel(4) */ a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(4) */ count(*), sum(d.v)
  from o27205 o, (select /*+ use_hash no_parallel_hash_join */ a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(0) */ count(*)
  from o27205 o
 where o.k <= 300
   and (select count(*)
          from (select /*+ use_hash no_merge */ a.v, a.k2 from i27205 a, t27205 b
                 where b.v = a.g + 1 and a.k2 <= 300) x
         where x.k2 = o.k) > 0;
show trace;
select /*+ recompile parallel(0) */ count(*), sum(d.c)
  from o27205 o, (select count(*) c from (select /*+ use_hash no_merge */ a.v, a.k2 from i27205 a, t27205 b
                   where b.v = a.g + 1 and a.k2 <= 300) x where x.k2 = o.k) d
 where o.k <= 300 using index ix_o27205(+);
show trace;
select /*+ recompile parallel(0) */ count(*), sum(d.v)
  from o27205 o, (select a.v from i27205 a, t27205 b where a.k2 = o.k and b.v = a.g + 1) d
