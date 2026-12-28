create table t_ci (id int primary key, sci varchar(20) collate utf8_en_ci, sb varchar(20) collate utf8_bin, scs varchar(20) collate utf8_en_cs);
insert into t_ci values (1,'abc','abc','abc'),(2,'ABC','ABC','ABC'),(3,'Abc','Abc','Abc'),(4,'abc ','abc ','abc ');
create table t_b (id int primary key, sb varchar(20) collate utf8_bin, sci varchar(20) collate utf8_en_ci);
insert into t_b values (1,'abc','abc'),(2,'ABC','ABC'),(3,'xyz','xyz');
create table t_ch (id int primary key, c4 char(4) collate utf8_en_ci, c8 char(8) collate utf8_en_ci);
insert into t_ch values (1,'abc','abc'),(2,'ABC','ABC'),(3,'abc','abcd');
create index i_ch on t_ch (c4, id);
create index i_ci on t_ci (sci, id);
