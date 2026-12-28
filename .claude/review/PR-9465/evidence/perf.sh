W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9465; BE=$W/tools/bench-env/bench-env; N=pr9465; R=$S/out/perf.tsv; : > $R
trap 'for a in base-release head-release; do ( . $S/src/lib.sh; arm $a; down ); done; $BE close $N' EXIT
$BE open $N 4 8 $HOME/pr9465/base-release $HOME/pr9465/head-release || exit 1
for a in base-release head-release; do cat > $S/src/start-$a.sh <<X
. $S/src/lib.sh; arm $a; up parallelism=1 max_parallel_workers=1; echo \$SPID > $S/out/pid-$a
X
$BE run $N bash $S/src/start-$a.sh; done
cat > $S/src/q.sh <<'X'
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm $1; n=$2 f=$3; p=$(cat $S/out/pid-$1)
perf stat -x, -e instructions:u,cycles:u -o $O/ps -p $p -- csql -u dba -i $f $D > $O/q.out 2>&1
t=$(/usr/bin/grep -aoE '(selected|affected)\. \([0-9.]+' $O/q.out | awk -F'(' '{s+=$2} END{print s*1000}')
echo -e "$1\t$n\t$t\t$(awk -F, '/instr/{i=$1} /cycles/{c=$1} END{print i"\t"c}' $O/ps)\t$(/usr/bin/grep -ac '^ERROR' $O/q.out)" >> $S/out/perf.tsv
X
i=0; mkdir -p $S/q; rm -f $S/q/*.sql
while IFS='|' read -r n q; do echo "$q;" > $S/q/$n.sql; done <<'X'
tochar_dt|select max(to_char(dt,'YYYY-MM-DD HH24:MI:SS')) from t
tochar_int|select max(to_char(i,'999,999')) from t
format_num|select max(format(n,2)) from t
cast_num|select max(cast(n as varchar)) from t
date_format|select max(date_format(dt,'%Y-%m-%d')) from t
todate|select max(to_date(to_char(dt,'YYYYMMDD'),'YYYYMMDD')) from t
nljoin|select /*+ ordered use_nl */ sum(t.n) from o, t where t.id=o.r
scan|select count(*) from t where i<500
groupby|select count(*) from (select i%1000 k,sum(n) from t group by i%1000) x
sort|select count(*) from (select s from t order by s desc limit 400000) x
X
python3 -c "
import random;random.seed(1)
open('$S/q/pk.sql','w').write(''.join('select i from t where id=%d;\n'%random.randint(1,500000) for _ in range(10000)))
open('$S/q/upd.sql','w').write(''.join('update o set r=r+0 where id=%d;\n'%random.randint(1,500000) for _ in range(4000)))"
for n in $(ls $S/q); do for a in base-release head-release; do $BE run $N bash $S/src/q.sh $a warm $S/q/$n; done; done; sed -i '/\twarm\t/d' $R
$BE check $N; echo "check rc=$?"
for r in 1 2 3 4 5; do for n in $(ls $S/q); do [ $((r%2)) = 1 ] && o="base-release head-release" || o="head-release base-release"; for a in $o; do $BE run $N bash $S/src/q.sh $a ${n%.sql} $S/q/$n; done; done; done
$BE check $N; echo "check rc=$?"; cat /proc/loadavg
