#!/bin/bash
# fresh.sh <label> <db> <reps>: each query on its own fresh table, run twice (the second is the cached plan), then once with trace
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; N=$3; O=$S/fr-$L; mkdir -p $O; W=
half() { # <tag> <partitioned|plain> <query>...
  T=$1; P=$2; shift 2
  { n=0; for Q in "$@"; do for k in $(seq $N); do n=$((n+1)); G=g_${T}_$n
      echo "drop table if exists $G;"
      if [ $P = part ]; then echo "create table $G (a int, b int not null, c varchar (200), primary key (b)) partition by hash (b) partitions 3;"
      else echo "create table $G (a int, b int not null, c varchar (200), primary key (b));"; fi
      echo "create index i_$G on $G (a, b);
insert into $G select null, rownum, repeat ('x', 150) from db_class x, db_class y, db_class z limit 60000;
${Q//@/$G};
${Q//@/$G};
set trace on;
${Q//@/$G};
show trace;
set trace off;
drop table $G;"; done; done; } > $O/$T.sql
  bash $S/bin/q.sh $L $DB $O/$T.sql > $O/$T.out
}
half A part "select /*+ PARALLEL (4) */ max (a), count (*) from @" & W="$W $!"
half B part "select /*+ PARALLEL (4) */ max (a), count (b) from @" & W="$W $!"
half C part "select /*+ PARALLEL (4) */ count (*), min (b), max (a), count (b), max (b) from @" & W="$W $!"
half D plain "select /*+ PARALLEL (4) */ max (a), count (*), count (b), min (b) from @" & W="$W $!"
wait $W
for T in A B C D; do
  echo "$L $T: $(/usr/bin/grep -E '^ +(NULL|[0-9]+)( +(NULL|[0-9]+))+ *$' $O/$T.out | awk '{$1=$1;print}' | sort | uniq -c | awk '{c=$1;$1="";printf "%s x%d;",$0,c}') traced parallel: $(/usr/bin/grep -cE 'parallel workers: [1-9]' $O/$T.out)/$N noscan: $(/usr/bin/grep -c noscan $O/$T.out) err: $(/usr/bin/grep -c ERROR $O/$T.out)"
done
