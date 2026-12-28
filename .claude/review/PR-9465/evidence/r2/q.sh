. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm $1; n=$2; p=$(cat $S/out/pid-$1)
perf stat -x, -e instructions:u,cycles:u -o $O/ps -p $p -- csql -u dba -i $S/q/$n.sql $D > $O/q.out 2>&1
t=$(/usr/bin/grep -aoE '(selected|affected)\. \([0-9.]+' $O/q.out | awk -F'(' '{s+=$2} END{print s*1000}')
echo -e "$1\t$n\t$t\t$(awk -F, '/instr/{i=$1} /cycles/{c=$1} END{print i"\t"c}' $O/ps)\t$(/usr/bin/grep -ac '^ERROR' $O/q.out)" >> $S/out/perf.tsv
