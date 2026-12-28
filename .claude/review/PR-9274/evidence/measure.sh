# instructions:u of 1,000 LIMIT 1 statements per table, dev/head alternating, 3 rounds
cd /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9274/db
OUT=../measure.csv
: > $OUT
for round in 1 2 3; do
  for tb in s m t; do
    if [ $round = 2 ]; then order="head dev"; else order="dev head"; fi
    for b in $order; do
      ( . ../scripts/env.sh $b
        n=$(perf stat -x, -e instructions:u -- csql -S -u dba p9274 -i ../scripts/q_$tb.sql 2>&1 >/dev/null | /usr/bin/grep instructions | cut -d, -f1)
        echo "$round,$tb,$b,$n" >> $OUT )
    done
  done
done
cat $OUT
