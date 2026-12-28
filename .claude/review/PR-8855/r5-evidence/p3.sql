drop table if exists t_ch2;
create table t_ch2 (id int primary key, c4 char(4) collate utf8_en_ci);
insert into t_ch2 values (1,'abc'),(2,'ABC'),(3,'abc');
;plan detail
prepare s from 'select c4, id from t_ch2 where c4 = ? order by c4, id desc'; execute s using 'abc';
