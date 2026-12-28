#!/bin/bash
# two sessions: DDL on the foreign key while a DML transaction is open, both orders; then CS loaddb with a bad parent.  $1 = b|h  $2 = install
W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9477
export CUBRID=$S/runtime/$2/CUBRID CUBRID_DATABASES=$S/db/$1 CUBRID_TMP=/home/cubrid/.r94$1 CUBRID_MSG_LANG=en_US CUBRID_LANG=en_US
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib
cd $S/db/$1; Q="csql -u dba rv9477$1"
$Q -c "create table lp(id int primary key); insert into lp values(1); create table lc(id int primary key, pid int); insert into lc values(1,1);" >/dev/null
echo "== add FK while an insert is open"
{ echo "insert into lc values(2,1);"; sleep 6; echo "insert into lc values(3,77);"; echo "commit;"; } | $Q --no-auto-commit 2>&1 | grep -E "ERROR|affected" &
sleep 2; $Q -c "alter table lc add constraint lfk foreign key(pid) references lp(id)" 2>&1 | grep -E "ERROR|OK|imeout|imed" ; wait
$Q -c "delete from lc where id=3; alter table lc add constraint lfk foreign key(pid) references lp(id)" | grep -E "ERROR|OK"
echo "== drop FK while an insert is open"
{ echo "insert into lc values(4,1);"; sleep 6; echo "insert into lc values(5,77);"; echo "commit;"; } | $Q --no-auto-commit 2>&1 | grep -E "ERROR|affected" &
sleep 2; $Q -c "alter table lc drop foreign key lfk" 2>&1 | grep -E "ERROR|OK|imeout|imed" ; wait
echo "== insert while add FK is open"
$Q -c "alter table lc drop foreign key lfk" | grep -E "ERROR|OK"
{ echo "alter table lc add constraint lfk foreign key(pid) references lp(id);"; sleep 2; echo "commit;"; } | $Q --no-auto-commit 2>&1 | grep -E "ERROR|OK" &
sleep 1; $Q -c "insert into lc values(6,77)" 2>&1 | grep -E "ERROR|affected"; wait
$Q -c "select id,pid from lc order by id" | grep -E "^ +[0-9]"
echo "== CS loaddb, good then bad parent"
printf '%%class lc (id pid)\n10 1\n11 NULL\n12 1\n' > good.obj; printf '%%class lc (id pid)\n20 1\n21 88\n' > bad.obj
cubrid loaddb -C -u dba -d good.obj rv9477$1 2>&1 | grep -iE "error|foreign|insert|loaded" 
cubrid loaddb -C -u dba -d bad.obj rv9477$1 2>&1 | grep -iE "error|foreign|insert|loaded"
$Q -c "select id,pid from lc order by id" | grep -E "^ +[0-9]"
