;plan simple
select 'B1 derived hex'; prepare s from 'select d.id, hex(d.c4) from (select id, c4 from t_ch where c4 = ?) d where hex(d.c4) = hex(''ABC '') order by 1'; execute s using 'abc';
select 'B2 derived join same type'; prepare s from 'select d.id, j.id from (select id, c4 from t_ch where c4 = ?) d, t_j j where j.c4 = d.c4 order by 1,2'; execute s using 'abc';
select 'B3 derived join bin'; prepare s from 'select d.id, j.id from (select id, c4 from t_ch where c4 = ?) d, t_j j where j.cb = d.c4 order by 1,2'; execute s using 'abc';
select 'B4 derived outer select'; prepare s from 'select d.id, d.c4, hex(d.c4), d.c4 || ''|'' from (select id, c4 from t_ch where c4 = ?) d order by d.c4, d.id desc'; execute s using 'abc';
select 'B5 derived no_merge'; prepare s from 'select /*+ NO_MERGE */ d.id, hex(d.c4) from (select id, c4 from t_ch where c4 = ? limit 10) d where hex(d.c4) = hex(''ABC '') order by 1'; execute s using 'abc';
select 'B6 derived join hex'; prepare s from 'select d.id, j.id from (select id, c4 from t_ch where c4 = ? limit 10) d, t_j j where j.c4 = d.c4 and hex(j.c4) = hex(''ABC '') order by 1,2'; execute s using 'abc';
select 'B7 view'; prepare s from 'select v.id, hex(v.c4) from v_ch v, t_j j where j.c4 = v.c4 and hex(v.c4) <> hex(j.c4) order by 1'; execute s using 'abc';
select 'B8 derived limit join c8'; prepare s from 'select d.id, x.id from (select id, c4 from t_ch where c4 = ? limit 10) d, t_ch x where x.c8 = d.c4 order by 1,2'; execute s using 'abc';
select 'B9 union'; prepare s from 'select id, c4 from t_ch where c4 = ? union all select id, c4 from t_j where c4 = ? order by 2, 1 desc'; execute s using 'abc', 'abc';
select 'B10 cte'; prepare s from 'with c as (select id, c4 from t_ch where c4 = ?) select c.id, j.id from c, t_j j where j.c4 = c.c4 and hex(j.c4) <> hex(c.c4) order by 1,2'; execute s using 'abc';
