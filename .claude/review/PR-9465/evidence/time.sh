W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9465; BE=$W/tools/bench-env/bench-env; N=pr9465; R=$S/out/perf.tsv; mv $R $S/out/perf1.tsv; : > $R; rm -f $S/q/*.sql
trap 'for a in base-release head-release; do ( . $S/src/lib.sh; arm $a; down ); done; $BE close $N' EXIT
$BE open $N 4 8 $HOME/pr9465/base-release $HOME/pr9465/head-release || exit 1
for a in base-release head-release; do $BE run $N bash $S/src/start-$a.sh; done
echo "select max(time_format(cast(dt as time),'%H:%i:%s')) from t;" > $S/q/tf_time.sql; echo "select max(time_format(dt,'%H:%i:%s')) from t;" > $S/q/tf_datetime.sql; echo "select max(cast(dt as time)) from t;" > $S/q/cast_only.sql
for r in 0 1 2 3 4 5; do for n in cast_only tf_time tf_datetime; do [ $((r%2)) = 1 ] && o="base-release head-release" || o="head-release base-release"; for a in $o; do $BE run $N bash $S/src/q.sh $a $n $S/q/$n.sql; done; done; [ $r = 0 ] && : > $R; done
$BE check $N > /dev/null; echo "check rc=$?"
p=$(cat $S/out/pid-head-release); perf record -o $S/out/tf.data -e cycles:u -p $p -- csql -u dba -i $S/q/tf_time.sql p9465rh > /dev/null 2>&1 || true
( . $S/src/lib.sh; arm head-release; perf record -o $S/out/tf.data -e cycles:u --call-graph lbr -p $p -- csql -u dba -i $S/q/tf_time.sql $D > /dev/null 2>&1 || perf record -o $S/out/tf.data -e cycles:u -p $p -- csql -u dba -i $S/q/tf_time.sql $D > /dev/null 2>&1; perf report -i $S/out/tf.data --stdio --no-children -g none 2>/dev/null | /usr/bin/grep -v '^#' | head -14 )
