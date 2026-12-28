#!/bin/bash
# others.sh <label> <db> <reps>: every aggregate shape beside two appending sessions per table (tables n2, p2 of live.sh)
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; N=$3; O=$S/oth-$L; mkdir -p $O; W=; R=
for w in 1 2; do for t in n2 p2; do bash $S/q.sh $L $DB $S/live-$L/w$w$t.sql --no-auto-commit > $O/w$w$t.out & W="$W $!"; done; done
sleep 1
i=0; declare -A Q
while read -r q; do for t in n2 p2; do i=$((i+1)); Q[$i]="${q/@/$t}"
  { echo "set trace on;"; for k in $(seq $N); do echo "${Q[$i]};"; echo "show trace;"; done; } > $O/r$i.sql
  bash $S/q.sh $L $DB $O/r$i.sql > $O/r$i.out & R="$R $!"; done
done <<'X'
select max(a), min(b) from @
select max(a), max(b), min(a), min(b) from @
select count(b), max(a), min(b), count(*) from @
select max(a), count(b), sum(b) from @
select /*+ NO_PARALLEL_SCAN */ max(a), min(b), count(*) from @
X
wait $R; kill $W 2>/dev/null; wait 2>/dev/null
for k in $(seq $i); do
  echo "$L [${Q[$k]}] $(/usr/bin/grep -E '^( +(NULL|[0-9]+)){2,} *$' $O/r$k.out | awk '{$1=$1;print}' | sort | uniq -c | awk '{c=$1;$1="";printf "%s x%d;",$0,c}') gave-up/scan: $(/usr/bin/grep -cE 'SCAN \(table.*\((heap|index|btree) time: [0-9]+, fetch: [1-9]' $O/r$k.out) workers>0: $(/usr/bin/grep -cE 'parallel workers: [1-9]' $O/r$k.out) err: $(/usr/bin/grep -c ERROR $O/r$k.out)"
done
