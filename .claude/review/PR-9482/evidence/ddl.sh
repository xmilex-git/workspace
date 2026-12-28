. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh $1
cd $CUBRID_DATABASES; i=0
while [ $(date +%s) -lt $2 ]; do i=$((i+1))
cat > ddl.sql <<S
create index ix_v on st(v) with online;
create unique index ux_v on st(v, d) with online;
alter table st reorganize partition p3 into (partition p3 values less than ('2023-02'), partition p4 values less than maxvalue);
drop index ix_v on st;
alter table st reorganize partition p3, p4 into (partition p3 values less than maxvalue);
alter table st comment = 'c$i';
S
csql -u dba -i ddl.sql rdb >> ddl.out 2>&1; done; echo "ddl loops=$i"
