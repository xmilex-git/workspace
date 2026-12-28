#!/bin/bash
# many.sh <label> <db>: 3 readers of max(a), count(*) on n2 beside 4 appending sessions, plus the fresh-table probe with its trace
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; O=$S/many-$L; mkdir -p $O; W=; R=
for w in 1 2 3 4; do
  { for i in $(seq 3000); do echo "insert into n2 select 200000+$w*1000000+rownum, 200000+$w*1000000+rownum, 'w' from db_class x, db_class y limit 600;"; echo "rollback;"; done; } > $O/w$w.sql
  bash $S/q.sh $L $DB $O/w$w.sql --no-auto-commit > $O/w$w.out & W="$W $!"
done
{ echo "set trace on;"; for k in $(seq 400); do echo "select max(a), count(*) from n2;"; echo "show trace;"; done; } > $O/r.sql
for r in 1 2 3; do bash $S/q.sh $L $DB $O/r.sql > $O/r$r.out & R="$R $!"; done
wait $R; kill $W 2>/dev/null; wait 2>/dev/null
echo "$L live: $(cat $O/r[123].out | /usr/bin/grep -E '^ +[0-9]+ +[0-9]+ *$' | awk '{print $1"/"$2}' | sort | uniq -c | tr '\n' ';') gave-up: $(cat $O/r[123].out | /usr/bin/grep -cE 'SCAN \(table.*\((heap|index) time: [0-9]+, fetch: [1-9]') workers>0: $(cat $O/r[123].out | /usr/bin/grep -cE 'parallel workers: [1-9]') err: $(cat $O/r[123].out | /usr/bin/grep -c ERROR)"
