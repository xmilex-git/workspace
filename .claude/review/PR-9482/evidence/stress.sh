# stress.sh <label> <secs>
L=$1; . /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh $L
cd $CUBRID_DATABASES; rm -f w1.out w2.out w3.out w4.out ddl.out
cat > st.sql <<'S'
drop table if exists st;
create table st (id int, d date, s varchar(20), v int, primary key(id,d)) partition by range (to_char(d,'YYYY-MM')) (partition p0 values less than ('2020-07'), partition p1 values less than ('2021-04'), partition p2 values less than ('2022-08'), partition p3 values less than maxvalue);
S
csql -u dba -i st.sql rdb > st.out 2>&1
end=$(( $(date +%s) + $2 ))
for n in 1 2 3 4; do bash $R/dml.sh $L $n $end & done; bash $R/ddl.sh $L $end & wait
cat > chk.sql <<'S'
select count(*) from st;
select 'misrouted', (select count(*) from st__p__p0 where to_char(d,'YYYY-MM') >= '2020-07') + (select count(*) from st__p__p1 where to_char(d,'YYYY-MM') < '2020-07' or to_char(d,'YYYY-MM') >= '2021-04') + (select count(*) from st__p__p2 where to_char(d,'YYYY-MM') < '2021-04' or to_char(d,'YYYY-MM') >= '2022-08') as n;
S
timeout 30 csql -u dba -i chk.sql rdb | /usr/bin/grep -vE '^$|selected'
echo "ERRORS:"; cat w?.out ddl.out | /usr/bin/grep -h -A1 '^ERROR' | /usr/bin/grep -v '^--' | sed -E 's/[0-9]+/N/g' | cut -c1-110 | sort | uniq -c | sort -rn | head -12
pgrep -u cubrid -f "$CUBRID/bin/cub_server" >/dev/null 2>&1; ls -t $CUBRID/log/server/*.err | head -1 | xargs /usr/bin/grep -ciE "assert|abort|FATAL"
