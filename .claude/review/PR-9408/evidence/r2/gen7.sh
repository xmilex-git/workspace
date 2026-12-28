#!/bin/bash
# gen6.sh: one cached plan executed with values of other types, NULL, overflow, 0 and far scales; big rows for parallel workers
echo "set trace on; drop table if exists w; create table w as select id, k, i, n, cast (n * 1000000 as numeric (38,10)) m from t where id <= 3000; drop table if exists u; create table u (a int); create index u_i on u (a); insert into u values (1),(2); update statistics on w, u;"
V=("150" "150.5" "'150'" "null" "15e1" "-7" "0" "99999999999999999999999999999999999999" "-99999999999999999999999999999999999999" "0.00000000000000000000000000000000000001" "9223372036854775807" "'x'" "150")
one () { echo "prepare q from '${1//\'/\'\'}';"; for v in "${V[@]}"; do echo "execute q using $v;"; echo "show trace;"; done; echo "deallocate prepare q;"; }
two () { echo "prepare q from '${1//\'/\'\'}';"; for v in "${V[@]}"; do echo "execute q using $v, $v;"; echo "show trace;"; done; echo "execute q using 99999999999999999999, -99999999999999999999;"; echo "deallocate prepare q;"; }
C="select count(*), sum (k), min (n), max (n) from"
for x in "n > ? * (1.0 / 3)" "n <= ? / 3.0" "n < ? * 10" "n >= ? - 1.0 / 3" "n <> cast (? as numeric (38,20)) / 7" "? / 3.0 > n" "n > cast (? as bigint) + 1" "n = ? / 4.0"; do one "$C t where k < 9 and $x"; one "$C w where $x"; done
one "$C t where k = 1000 and n > 1.0 / ?"; one "$C w where n > 1.0 / ?"; one "$C w where n > ? / 0.0 and k = 1000"
two "$C t where k < 9 and n > ? * ?"; two "$C w where n < ? * ? and k < 50"; two "$C t where n between ? / 3.0 and ? * (10.0 / 3)"
two "$C w where n in (? / 4.0, ? * (1.0 / 4), 5)"; two "$C w where m > ? / 3.0 or not (n <> ? * (1.0 / 4))"; two "$C w where k < 9 and (n = ? / 4.0 or m < ? * (1.0 / 3))"
two "select sum (n - ? / 3.0), count (*) from w where n > ? / 3.0"
one "select /*+ ordered use_nl (b) */ count (*), sum (b.k) from u a, w b where b.n > ? / 3.0"
one "select count (*) from u a where exists (select 1 from w b where b.n > ? * (1.0 / 3) and b.k = a.a)"
one "update w set k = k + 0 where k < 9 and n > ? * (1.0 / 3)"; one "delete from w where n < ? * (1.0 / 3) and id > 2990"
echo "$C w where n > 10.0 / 3; $C w where n <= -10.0 / 3; $C w where n = 10.0 / 4; $C w where k = 3 and n > 1.0 / 3 * 1e0;"
echo "$C w; drop table w;"
