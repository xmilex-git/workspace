# dml.sh <label> <n> <end epoch>
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh $1
cd $CUBRID_DATABASES; i=0
while [ $(date +%s) -lt $3 ]; do i=$((i+1)); b=$(( ($2*1000000) + i*10000 ))
cat > w$2.sql <<S
insert into st select id+$b, d, s, v from src where id<=3000;
update st set d = d + 200, v = 1 where id between $b and $b+600;
select count(*), sum(v) from st where d = date'2020-05-05';
select /*+ parallel(4) ordered use_nl(a) */ count(*) from src x, st a where a.id = x.id+$b and a.d = x.d;
insert into st select id+$b+5000, d, s, v from src where id<=2000;
delete from st where id between $b and $b+9999 and mod(id,3)<>0;
S
if [ $((i % 4)) = 0 ]; then timeout -s KILL 0.$((RANDOM % 9 + 1)) csql -u dba -i w$2.sql rdb >> w$2.out 2>&1; else csql -u dba -i w$2.sql rdb >> w$2.out 2>&1; fi
done; echo "dml $2 loops=$i"
