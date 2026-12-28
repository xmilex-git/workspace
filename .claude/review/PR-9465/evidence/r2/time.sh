# one turn: load both arms, one warm round, seven alternating rounds, stop, delete the databases
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; BE=$W/tools/bench-env/bench-env; N=pr9465; A2="base-release head-release"
trap 'for a in $A2; do ( arm $a; down ); done; $BE close $N; ls /bench/ssd/pr9465/db' EXIT
$BE open $N 4 8 $B/inst/base-release $B/inst/head-release || exit 1
for a in $A2; do $BE run $N bash $S/src/startload.sh $a & done; wait
mkdir -p $S/q; rm -f $S/q/tf_time.sql $S/q/tf_str.sql $S/q/tf_datetime.sql $S/q/tf_time_tzr.sql
echo "select max(time_format(cast(dt as time),'%H:%i:%s')) from t;" > $S/q/tf_time.sql; echo "select max(time_format(s,'%H:%i:%s')) from t;" > $S/q/tf_str.sql
echo "select max(time_format(dt,'%H:%i:%s')) from t;" > $S/q/tf_datetime.sql; echo "select max(time_format(cast(dt as time),'%H:%i:%s %TZR')) from t;" > $S/q/tf_time_tzr.sql
for r in 0 1 2 3 4 5 6 7; do for n in tf_time tf_str tf_datetime tf_time_tzr; do [ $((r%2)) = 1 ] && o="$A2" || o="head-release base-release"; for a in $o; do $BE run $N bash $S/src/q.sh $a $n; done; done; [ $r = 0 ] && : > $S/out/perf.tsv; done
$BE check $N; echo "check rc=$? load $(cat /proc/loadavg)"; $W/.venv/bin/python3 $S/src/sum.py
