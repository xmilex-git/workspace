# usage: bash run.sh <head|base> <label> ; server must not be running
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8962
B=$1; L=$2
source $S/smoke/env.sh $B
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
O=$S/smoke/out/$L; mkdir -p $O
[ "$(command -v cubrid)" = "$CUBRID/bin/cubrid" ] || { echo "wrong cubrid"; exit 1; }
rm -f $CUBRID/log/server/pr8962db_*.err 2>/dev/null
$CTL start pr8962db > $O/start.log 2>&1; grep RESULT $O/start.log
cubrid paramdump -C pr8962db 2>/dev/null | /usr/bin/grep -E '\] (parallelism|parallel_scan_page_threshold|parallel_index_scan_page_threshold|use_system_malloc|data_buffer_size)=' > $O/params.txt
for f in ${QFILES:-$S/smoke/q/q*.sql}; do
  n=$(basename $f .sql)
  t0=$(date +%s.%N)
  timeout 180 csql -u dba pr8962db -i $f > $O/$n.out 2>&1; rc=$?
  t1=$(date +%s.%N)
  printf 'SET TRACE ON;\n%s\nSHOW TRACE;\n' "$(cat $f)" > $O/$n.trace.sql
  timeout 180 csql -u dba pr8962db -i $O/$n.trace.sql > $O/$n.trace 2>&1; rc2=$?
  w=$(/usr/bin/grep -o -E 'parallel workers: [0-9]+' $O/$n.trace | sort | uniq -c | tr '\n' ';')
  printf '%s rc=%s rc2=%s sec=%.2f workers=[%s]\n' $n $rc $rc2 $(echo "$t1 - $t0" | bc) "$w" >> $O/summary.txt
done
$CTL stop pr8962db > $O/stop.log 2>&1; grep -E 'RESULT|MASTER' $O/stop.log
cp $CUBRID/log/server/pr8962db_*.err $O/ 2>/dev/null
/usr/bin/grep -c -E 'restrack|tracked res_ptr|Assertion|assert' $O/*.err 2>/dev/null
ls $CUBRID/../core* $S/db/core* 2>/dev/null
cat $O/summary.txt
