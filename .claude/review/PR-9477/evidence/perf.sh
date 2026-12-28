#!/bin/bash
# instructions of one 50,000-row statement, release builds, stand-alone, builds alternate in each round
W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9477
arm(){ export CUBRID=$S/runtime/$1/CUBRID CUBRID_DATABASES=$S/db/perf CUBRID_TMP=/home/cubrid/.r94b LD_LIBRARY_PATH=$S/runtime/$1/CUBRID/lib CUBRID_MSG_LANG=en_US; export PATH=$S/runtime/$1/CUBRID/bin:/usr/bin:/bin; }
cp $S/b.conf $S/runtime/base-release/CUBRID/conf/cubrid.conf; cp $S/b.conf $S/runtime/head-release2/CUBRID/conf/cubrid.conf
mkdir -p $S/db/perf; cd $S/db/perf; [ -f databases.txt ] || : > databases.txt
arm base-release
if [ ! -f pf ]; then
cubrid createdb --db-volume-size=256M --log-volume-size=128M pf en_US.utf8 > create.log 2>&1
cols=$(for i in $(seq 1 20); do printf ', c%d int' $i; done); vals=$(for i in $(seq 1 20); do printf ', n'; done)
cat > mk.sql <<Q
create table par(id int primary key); insert into par select rownum from db_attribute a, db_class b limit 1000;
create table x1(id int primary key $cols);
insert into x1 select n $vals from (select rownum n from db_attribute a, db_attribute b limit 50000) t;
create table x5(id int primary key $cols); insert into x5 select * from x1;
create index i1 on x5(c1); create index i2 on x5(c2); create index i3 on x5(c3); create index i4 on x5(c4);
create table xf(id int primary key $cols); insert into xf select * from x1; update xf set c1=mod(c1,1000)+1;
alter table xf add constraint ff foreign key(c1) references par(id);
Q
csql -S -u dba -i mk.sql pf > mk.out 2>&1; grep ERROR mk.out
fi
for r in 1 2 3; do for a in base-release head-release2; do arm $a
for q in "none:select 1" "x1:update x1 set c20=c20+1" "x5:update x5 set c20=c20+1" "xf_other:update xf set c20=c20+1" "xf_key:update xf set c1=mod(c1,1000)+1"; do
n=$(perf stat -x, -e instructions:u csql -S -u dba --no-auto-commit -c "${q#*:}" pf 2>&1 >/dev/null | grep instructions | cut -d, -f1); echo "$r $a ${q%%:*} $n"
done; done; done
