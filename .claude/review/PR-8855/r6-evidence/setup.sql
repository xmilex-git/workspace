create table t_ch (id int primary key, c4 char(4) collate utf8_en_ci, c8 char(8) collate utf8_en_ci, c4b char(4) collate utf8_en_ci, cb char(4) collate utf8_bin, vc varchar(8) collate utf8_en_ci, n4 nchar(4) collate utf8_en_ci);
insert into t_ch values (1,'abc','abc','ABC','abc','abc','abc'),(2,'ABC','ABC','abc','ABC','abc ','ABC'),(3,'abc','abcd','xyz','abc','ABC','abc'),(4,'Abc','abc','Abc','Abc','Abc','Abc'),(5,null,null,null,null,null,null);
create index i_ch on t_ch (c4, id);
create table t_j (id int primary key, c4 char(4) collate utf8_en_ci, cb char(4) collate utf8_bin);
insert into t_j values (10,'abc','abc'),(20,'ABC','ABC'),(30,'xyz','xyz'),(40,'abc ','abc');
create table t_i (id int primary key, c4 char(4) collate iso88591_en_ci) collate iso88591_bin;
insert into t_i values (1,'abc'),(2,'ABC'),(3,'abc');
create view v_ch as select id, c4 from t_ch where c4 = 'abc';
