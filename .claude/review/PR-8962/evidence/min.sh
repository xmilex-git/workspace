S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8962
source $S/smoke/env.sh $1
export CUBRID_DATABASES=$S/db2
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
O=$S/smoke/out/min-$1; mkdir -p $O
cd $S/db2; [ -f databases.txt ] || touch databases.txt
if [ ! -f $S/db2/pr8962db ]; then cubrid createdb -F $S/db2 --db-volume-size=128M --log-volume-size=64M pr8962db en_US.utf8 > $O/createdb.log 2>&1; csql -u dba -S pr8962db -i $S/smoke/min-fixture.sql > $O/fixture.log 2>&1; fi
rm -f $CUBRID/log/server/pr8962db_*.err
$CTL start pr8962db > $O/start.log 2>&1; grep RESULT $O/start.log
for i in 1 2; do csql -u dba pr8962db -i $S/smoke/min-query.sql > $O/run$i.out 2>&1; echo "run$i rc=$? row=$(awk '/^=+$/{getline; print; exit}' $O/run$i.out | tr -s ' ')"; done
printf 'SET TRACE ON;\n%s\nSHOW TRACE;\n' "$(cat $S/smoke/min-query.sql)" > $O/trace.sql
csql -u dba pr8962db -i $O/trace.sql > $O/trace.out 2>&1; echo "trace rc=$? $(/usr/bin/grep -o -E 'parallel workers: [0-9]+' $O/trace.out | head -1)"
$CTL stop pr8962db > $O/stop.log 2>&1; grep -E 'RESULT|MASTER' $O/stop.log
cp $CUBRID/log/server/pr8962db_*.err $O/ 2>/dev/null
/usr/bin/grep -h 'tracked res_ptr=' $O/*.err | sort | uniq -c
