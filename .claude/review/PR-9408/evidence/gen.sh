#!/bin/bash
# prints the probe: p "<sql>" "<using>" -> the rows, then the trace
echo "set trace on;"
p () { echo "select '#$((++N)) $(sed "s/'/''/g" <<< "$1 << $2")' q;"; if [ -n "$2" ]; then echo "prepare q from '$(sed "s/'/''/g" <<< "$1")';"; echo "execute q using $2;"; echo "show trace;"; echo "deallocate prepare q;"; else echo "$1;"; echo "show trace;"; fi; }
A="select count(*), sum(id) from t where"
# baseline and the ticket's shapes
p "$A i > ? + 1" 500
p "$A i > cast(? as int)" "'500'"
# numeric constants with many digits
p "$A k < 9 and n > ? * 1.23456789012345678901234567890" 50
p "$A k < 9 and n > ? * (1.0 / 3)" 150
p "$A k < 9 and n > ? * 1.1" 50
p "$A k < 9 and n > ? - 1.0 / 3" 50
p "$A k < 9 and n > round (? / 3.0, 2)" 150
p "$A k < 9 and n > cast (? as numeric (38, 30)) * cast (? as numeric (38, 30))" "7.123456789012345678901234567891, 7.123456789012345678901234567891"
p "$A k < 9 and n > sqrt (?)" 2500
p "$A k < 9 and n > ? + 0.1" 50
# operators that read storage
p "$A i > index_cardinality ('t', 't_i', ?)" 0
p "$A i > index_cardinality ('t', 't_i', ?) + 1" 0
p "$A k = 1000 and i > index_cardinality ('t', 't_i', ?)" 0
# a constant that fails, no row needs it
p "$A k = 1000 and i > cast (cast (? as varchar (10)) as int)" "'x'"
# shared operand as an output column / aggregate
p "select count(*), sum (x), sum (y) from (select /*+ no_merge */ id * 2 x, cast (10 as numeric (10,2)) y from t where n > cast (10 as numeric (10,2))) a" ""
p "select sum (n - cast (10 as numeric (10,2))), sum (cast (10 as numeric (10,2))) from t where n > cast (10 as numeric (10,2))" ""
p "select max (n - cast (10 as numeric (10,2)) * 1.5), count (*) from t where n > cast (10 as numeric (10,2)) * 1.5" ""
# IN, BETWEEN, two once terms
p "$A i between ? + 1 and ? * 2" "10, 300"
p "$A i in (? + 1, ? * 2, 7)" "10, 300"
p "$A dt >= cast (? as date) and dt < cast (? as date) + 30" "'2024-06-01', '2024-06-01'"
p "$A s = upper (trim (?))" "' S0010 '"
