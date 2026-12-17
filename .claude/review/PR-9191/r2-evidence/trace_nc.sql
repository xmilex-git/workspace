set system parameters 'max_subquery_cache_size=0';
set trace on;
select /* T9 */ o.id, (select (select count(*) from sb c where c.a_id > o.k * 500) + a.v from sa a where a.k = o.k order by a.v desc, a.id limit 1) as w from so o where o.id = 1;
show trace;
