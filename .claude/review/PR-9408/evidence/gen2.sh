#!/bin/bash
echo "drop table if exists tiny; create table tiny as select * from t where id <= 600; drop table if exists u; create table u (a int); create index u_i on u (a); insert into u values (1),(2); update statistics on tiny, u; set trace on;"
p () { echo "select '#$((++N)) $(sed "s/'/''/g" <<< "$1 << $2")' q;"; if [ -n "$2" ]; then echo "prepare q from '$(sed "s/'/''/g" <<< "$1")';"; echo "execute q using $2;"; echo "show trace;"; echo "deallocate prepare q;"; else echo "$1;"; echo "show trace;"; fi; }
A="select count(*), sum(k) from tiny where"
p "$A k < 9 and n > ? / 3.0" 150
p "$A n > ? / 3.0" 150
p "$A k < 9 and n > ? * (1.0 / 3)" 150
p "$A k < 9 and n > round (? / 3.0, 2)" 150
p "$A k < 9 and n > cast (? / 3.0 as numeric (12,2))" 150
p "$A k < 9 and n > cast (? as numeric (38, 30)) * cast (? as numeric (38, 30))" "7.123456789012345678901234567891, 7.123456789012345678901234567891"
A="select count(*), sum(k) from t where"
p "$A k < 9 and n > ? / 3.0" 150
p "$A k < 9 and n > cast (? / 3.0 as numeric (12,2))" 150
p "$A k < 9 and n > ? / 4.0" 150
# plain selects, joins, order by, subqueries: the filter iterators
I="index_cardinality ('u', 'u_i', ?)"
for f in "$I" "estimated_table_rows ('u')" ; do :; done
p "select id, i from t where i > $I and id < 5" 0
p "select a.id, b.k from tiny a, t b where a.id = b.id and b.i > $I and a.id < 5" 0
p "select /*+ ordered use_nl(b) */ count(*) from u a, t b where b.i > $I" 0
p "select /*+ use_hash */ count(*) from tiny a, t b where a.id = b.id and b.i > $I" 0
p "select k, count(*) from t where i > $I and k < 3 group by k" 0
p "select id from t where i > $I order by id desc limit 2" 0
p "select count(*) from tiny a where exists (select 1 from t b where b.i > $I and b.id = a.id + 1)" 0
p "select count(*) from (select id, i from t where i > $I union all select id, i from tiny) x" 0
