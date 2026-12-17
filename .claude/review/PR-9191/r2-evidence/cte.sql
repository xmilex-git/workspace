set trace on;
with c as (select id, v from sa where v >= 0) select c.id, c.v, (select count(*) from sb b where b.a_id = c.id) as cnt from c order by c.v desc, c.id limit 5;
show trace;
