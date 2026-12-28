WS=/home/cubrid/dev/workspace
R=$WS/.git_ignored_dir/scratch/pr8968/run
export CUBRID=$HOME/optdebug/CUBRID-pr8968-r2
export PATH=$CUBRID/bin:$PATH
export LD_LIBRARY_PATH=$CUBRID/lib
export CUBRID_DATABASES=$R/dbs
DB=pr8968r2
m() { cubrid plandump $DB 2>/dev/null | grep -m4 -E '^(Inserts|Fix|Unfix|Lookups):' > $R/$1; }
d() { echo "$1: $(paste $R/a.txt $R/b.txt | awk '{printf "%s %+d  ", $1, $4-$2}') $(grep -m1 -o 'parallel workers: [0-9]*' $R/x.out) count=$(grep -A2 'count' $R/x.out | sed -n 3p | tr -s ' ')"; }
cubrid plandump -d $DB > /dev/null 2>&1
m a.txt; csql -u dba $DB -i $R/s_trace.sql > $R/x.out 2>&1; m b.txt; d "after drop (insert)"
for i in 1 2; do m a.txt; csql -u dba $DB -i $R/s_trace.sql > $R/x.out 2>&1; m b.txt; d "cached $i"; done
