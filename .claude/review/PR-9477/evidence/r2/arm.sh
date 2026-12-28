#!/bin/bash
# $1 = install label under runtime/  $2 = claimed db name (b9477|h9477); results in out/<label>/
R=/home/cubrid/dev/workspace; S=$R/.git_ignored_dir/scratch/pr9477
export CUBRID=$S/runtime/$1/CUBRID CUBRID_DATABASES=$S/db/$1 CUBRID_TMP=/home/cubrid/.r94${2:0:1} CUBRID_MSG_LANG=en_US CUBRID_LANG=en_US
export PATH=$CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$CUBRID/lib
O=$S/out/$1; D=$2; mkdir -p $O $CUBRID_DATABASES $CUBRID_TMP; cd $CUBRID_DATABASES || exit 1
P=$(grep -oP '^cubrid_port_id=\K\d+' $R/.git_ignored_dir/conf/$D.conf); BP=$([ $D = b9477 ] && echo 25300 || echo 25400)
{ echo "[service]"; echo "service=server"; echo "[common]"; echo "cubrid_port_id=$P"; echo "data_buffer_size=512M"; echo "db_volume_size=128M"; echo "log_volume_size=64M"; echo "stored_procedure=no"; echo "double_write_buffer_size=0"; } > $CUBRID/conf/cubrid.conf
cat > $CUBRID/conf/cubrid_broker.conf <<Q
[broker]
MASTER_SHM_ID=$BP
ADMIN_LOG_FILE=log/broker/cubrid_broker.log
[%q]
SERVICE=ON
BROKER_PORT=$BP
MIN_NUM_APPL_SERVER=2
MAX_NUM_APPL_SERVER=4
APPL_SERVER_SHM_ID=$((BP+1))
Q
ctl(){ $R/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh "$@" 2>&1 | grep -E 'RESULT|MASTER'; }
[ -f databases.txt ] || : > databases.txt
[ -e $D ] || cubrid createdb --db-volume-size=128M --log-volume-size=64M $D en_US.utf8 > $O/create.log 2>&1
rm -f $S/t/flag.$D
LD_PRELOAD=$S/t/failm.$D.so ctl start $D
for f in s s2 s3; do csql -u dba -e -i $S/t/$f.sql $D > $O/$f.out 2>&1
  csql -u dba -c "select 1" $D >/dev/null 2>&1 || echo "SERVER GONE after $f"
  # each file has its own objects: a fresh database state is made by dropping them
  csql -u dba -t -N -c "select 'drop view '||class_name||';' from db_class where is_system_class='NO' and class_type='VCLASS'" $D | grep -o 'drop view [a-z0-9]*;' > $O/drop.sql
  csql -u dba -t -N -c "select 'drop table '||class_name||' cascade constraints;' from db_class where is_system_class='NO' and class_type='CLASS' and class_name not in (select partition_class_name from db_partition)" $D | grep -o 'drop table [a-z0-9]* cascade constraints;' >> $O/drop.sql
  csql -u dba -i $O/drop.sql $D > $O/drop.out 2>&1
  echo "left after $f: $(csql -u dba -t -N -c "select count(*) from db_class where is_system_class='NO'" $D | tr -d ' \n')"
done
timeout 60 cubrid broker start > $O/broker.log 2>&1 < /dev/null
java -cp $CUBRID/jdbc/cubrid_jdbc.jar:$S/t Two $BP $D > $O/jdbc.out 2>&1
timeout 60 cubrid broker stop >> $O/broker.log 2>&1 < /dev/null
# failure of the preparation: the Nth heap_attrinfo_start_with_index () of the statement gets no memory
cols=$(for i in $(seq 1 135); do printf ', c%d int' $i; done)
csql -u dba -c "create table fp(id int primary key); insert into fp values(1); create table fc(id int primary key, pid int $cols, constraint ffk foreign key(pid) references fp(id)); insert into fc(id,pid) values(1,1);" $D > $O/fail.out 2>&1
try(){ echo "$1" > $S/t/flag.$D; e=$(csql -u dba -c "$2" $D 2>&1 | grep -E 'ERROR|affected' | cut -c1-90 | tr '\n' ' '); rm -f $S/t/flag.$D
  echo "N=$1 [$2] -> $e rows: $(csql -u dba -t -N -c 'select id,pid from fc order by id' $D | tr -s ' \n' ' ')"; csql -u dba -c "delete from fc where id>1; update fc set c2=0 where id=1; update fc set pid=1 where id=1 and pid<>1" $D > /dev/null 2>&1; }
for n in 1 2 3 4 5; do try $n "insert into fc(id,pid) values(10,999)"; done > $O/fail.txt
for n in 1 2 3 4 5 6 7; do try $n "update fc set pid=999 where id=1"; done >> $O/fail.txt
for n in 1 2 3 4 5 6; do try $n "update fc set c2=7 where id=1"; done >> $O/fail.txt
ctl stop $D
ls $CUBRID/log/server/ > $O/srvlogs; grep -lE 'ASSERT|assert' $CUBRID/log/server/* $CUBRID/log/*.err 2>/dev/null; find /data/core/ -name '*cub_server*' -newer $O/create.log 2>/dev/null | head
echo "DONE $1"
