#!/bin/bash
# differential shapes: no trace, every row printed; the same file runs on both builds
N=0
q () { local s=${1//\'/\'\'}; shift; echo "select '#$((++N))' p;"; echo "prepare q from '$s';"; for u in "$@"; do echo "execute q using $u;"; done; echo "deallocate prepare q;"; }
cat <<'S'
drop table if exists pt; create table pt (id int, k int, i int, n numeric(12,2), s varchar(20)) partition by hash (id) partitions 4;
insert into pt select id, k, i, n, s from t where id <= 4000;
drop table if exists w; create table w as select id, k, i, b, d, n, dt, s from t where id <= 3000; create index w_ki on w (k, i, n); create unique index w_id on w (id);
update w set i = null, n = null where mod (id, 11) = 0;
drop table if exists np; create table np (id int, n numeric (38,20), m numeric (38,0), f float, sh short);
insert into np select rownum, (rownum - 50) / 7.0, power (-10, mod (rownum, 37)), rownum / 3.0, rownum from t limit 100;
S
for op in '>' '<=' '=' '<>'; do
q "select count(*), sum(id), min(i) from w where i $op ? + 1" 50 50.5 "'50'" 2147483647 null -1 "'x'" 50
q "select count(*), sum(id) from w where n $op ? * 1.25" 50 50.12 "'40'" null 1e10 0
q "select count(*), sum(id) from w where n $op ? / 3.0 and k < 60" 150 100 0 null
q "select count(*), sum(id) from w where n $op 100 / ? and k < 60" 3 0 4 null
q "select count(*), sum(id) from w where cast (? as int) + 1 $op i and k <> 3" 50 "'x'" "'60'" null
q "select count(*), sum(id) from w where b $op cast (? as bigint) * 1000" 50 9223372036854775807 51
q "select count(*), sum(id) from w where d $op cast (? as double) / 4" 50 "'1e308'" 0
q "select count(*), sum(id) from w where dt $op cast (? as date) + 3" "'2024-06-01'" "'bad'" "'2024-12-31'"
q "select count(*), sum(id) from w where s $op cast (? as varchar (3))" "'s01'" "'s0100'" 5
q "select count(*), sum(id) from w where s $op concat (upper (?), '0')" "'s010'" null
q "select count(*), sum(id) from np where n $op cast (? as numeric (38,20)) * 1.00000000000000000001" 3 -7 0.14285714285714285714
q "select count(*), sum(id) from np where m $op ? * 1000000000000000000" 1 1000000000000000 99999999999999999999 -1
q "select count(*), sum(id) from np where m $op ? - (1.0 / 3)" 10 -10 99999999999999999999999999999999999999
q "select count(*), sum(id) from np where n $op cast (? as bigint)" 9223372036854775807 -9223372036854775808 3
q "select count(*), sum(id) from np where sh $op cast (? as short) + 1 and f $op cast (? as float) * 2" "5, 1" "40000, 1" "5, 'x'"
q "select count(*), sum(id) from pt where i $op ? + 1 and n < ? * 2" "50, 100" "50, 0" "2147483647, 1"
done
q "select id, i, i + (cast (? as int) + 1) from w where i > cast (? as int) + 1 and k = 7 order by id" "900, 900" "990, 900" "'x', 900" "900, 'x'"
q "select w.id, (select count(*) from t b where b.id <= 50 and b.k = w.k and b.i > ? + w.k) c, (select count(*) from t b where b.id <= 50 and b.i > ? * 2) e from w where w.id <= 8 order by 1" "3, 10" "0, 24" "3, null"
q "select /*+ ordered use_nl(b) */ count(*), sum (b.id) from w a left join w b on b.k = a.k and b.i > ? * 2 and b.n < ? / 3.0 where a.id < 30" "50, 100" "0, 0" "5, 330"
q "select k, count(*), sum (n - cast (10 as numeric (10,2))) from w where n > cast (10 as numeric (10,2)) and i < ? * 3 group by k having count(*) > ? - 3 order by k limit 5" "100, 5" "20, 1"
q "select count(*) from w where k = 3 and i > ? + 1 and n > ? * 1.5 using index w_ki" "50, 10" "50, 'x'"
q "select id from w where i > ? + 1 and n < ? / 3.0 order by id limit 3" "10, 300" "0, 330" "2, 0"
q "select id, level from w start with id = ? + 1 connect by prior id = id - 100 and i > ? * 2 order by id limit 6" "0, 0" "1, 3"
q "select count(*) from w a where exists (select 1 from w b where b.id = a.id + 1 and b.i > cast (? as int) + 1) and a.i < ? + 100" "50, 100" "'x', 100" "990, 900"
q "select count(*), sum (id) from w where nvl (? + 1, 5) < i and nullif (? * 2, 10) > k and coalesce (?, 3) + 1 <> k" "3, 20, 9" "null, 5, null" "1, 4, 1"
q "select count(*), sum (id) from w where i between ? + 1 and ? * 2 and i not in (? + 1, 77)" "10, 300, 50" "300, 10, 5" "10, null, 5"
q "select count(*), sum (id) from w where (i > ? + 1 or n < ? / 7.0) and (k = 2 or d > cast (? as double) * 2)" "900, 3, 10" "900, 0, 100" "5, 5, 'x'"
q "select sum (cast (5 as numeric (5,2)) * 2 + n), max (cast (5 as numeric (5,2)) * 2), count(*) from w where n > cast (5 as numeric (5,2)) * 2 and k < ? + 9" 3 0
q "select s, cast ('12' as numeric (38,10)) / 7 from w where n > cast ('12' as numeric (38,10)) / 7 and id < ? + 1 order by id" 6 3
q "select x, count(*) from (select cast ('12' as numeric (38,10)) / 7 x, id from w where n > cast ('12' as numeric (38,10)) / 7) v where id < ? group by x" 60
q "update w set k = k + 0 where i > ? + 1 and n > ? / 3.0" "50, 9" "50, 0"
q "delete from w where i = ? * 2 and s > concat (?, '0')" "25, 's'" "null, 's'"
q "select count(*), sum (id) from w where i > ? + 1" 50
S='create or replace function f9408 (a int) return int as c int; begin select count(*) into c from w where i > a + 1 and n > a / 3.0; if a > 900 then return c; end if; return c + f9408 (a + 300); end;'
echo "$S"; echo "select f9408 (10), f9408 (400), f9408 (950) from dual; select f9408 (id) from w where id < 4 order by id; drop function f9408;"
echo "drop table pt, w, np;"
