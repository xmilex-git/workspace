drop table if exists t;
create table t (c0 varchar, c1 double);
insert into t values ('', 1), ('a', 2), ('3', 3);
commit;
-- P1 issue shapes: three / two / one arm
select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then t.c0 when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))
union all
select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then t.c0 when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''));
select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))
union all
select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''));
select t.c1 from t where ((case t.c0 when 'x' then t.c0 end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))
union all
select t.c1 from t where ((case t.c0 when 'x' then t.c0 end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''));
-- P2 select-list folded value: long text, 3-byte result, two constants, then the first again
select substr(concat('A', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 3) as p2 from db_root;
select substr(concat('B', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 3) as p2 from db_root;
select substr(concat('A', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 3) as p2 from db_root;
-- P3 WHERE folded value: long text, 1-byte result
select count(*) as p3 from t where c0 = substr(concat('a', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 1);
select count(*) as p3 from t where c0 = substr(concat('3', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 1);
select count(*) as p3 from t where c0 = substr(concat('a', 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'), 1, 1);
-- P4 PREPARE/EXECUTE with a host variable inside the long expression, and its short twin
prepare s1 from 'select substr(concat(?, ''xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx''), 1, 3) as p4l from db_root';
execute s1 using 'A';
execute s1 using 'B';
execute s1 using 'A';
deallocate prepare s1;
prepare s2 from 'select substr(concat(?, ''xx''), 1, 3) as p4s from db_root';
execute s2 using 'A';
execute s2 using 'B';
deallocate prepare s2;
-- P5 literal of 254 bytes in the select list (its text is 256 with the quotes)
select 'yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy' as p5 from db_root;
-- P6 bit literal of 300 hex digits (150 bytes), and of 254 hex digits
select X'ABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABABAB' as p6a from db_root;
select X'CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC' as p6b from db_root;
-- P7 CASE folded to a string with a long text in the select list, two different literals
select (case 'm' when 'k0' then 'v0' when 'k1' then 'v1' when 'k2' then 'v2' when 'k3' then 'v3' when 'k4' then 'v4' when 'k5' then 'v5' when 'k6' then 'v6' when 'k7' then 'v7' when 'k8' then 'v8' when 'k9' then 'v9' when 'k10' then 'v10' when 'k11' then 'v11' when 'k12' then 'v12' when 'k13' then 'v13' when 'k14' then 'v14' when 'k15' then 'v15' when 'k16' then 'v16' when 'k17' then 'v17' when 'k18' then 'v18' when 'k19' then 'v19' when 'k20' then 'v20' when 'k21' then 'v21' when 'k22' then 'v22' when 'k23' then 'v23' when 'k24' then 'v24' when 'k25' then 'v25' when 'k26' then 'v26' when 'k27' then 'v27' when 'k28' then 'v28' when 'k29' then 'v29' else 'mm' end) as p7 from db_root;
select (case 'n' when 'k0' then 'v0' when 'k1' then 'v1' when 'k2' then 'v2' when 'k3' then 'v3' when 'k4' then 'v4' when 'k5' then 'v5' when 'k6' then 'v6' when 'k7' then 'v7' when 'k8' then 'v8' when 'k9' then 'v9' when 'k10' then 'v10' when 'k11' then 'v11' when 'k12' then 'v12' when 'k13' then 'v13' when 'k14' then 'v14' when 'k15' then 'v15' when 'k16' then 'v16' when 'k17' then 'v17' when 'k18' then 'v18' when 'k19' then 'v19' when 'k20' then 'v20' when 'k21' then 'v21' when 'k22' then 'v22' when 'k23' then 'v23' when 'k24' then 'v24' when 'k25' then 'v25' when 'k26' then 'v26' when 'k27' then 'v27' when 'k28' then 'v28' when 'k29' then 'v29' else 'nn' end) as p7 from db_root;
drop table t;
commit;
