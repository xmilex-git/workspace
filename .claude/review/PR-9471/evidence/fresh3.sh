#!/bin/bash
# fresh2.sh <label> <db>: one session, tables made with trace off, each query first on its own fresh table
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9471; L=$1; DB=$2; O=$S/fr3-$L; mkdir -p $O
half() { T=$1; shift
  { for Q in "$@"; do for k in 1 2; do echo "drop table if exists g_$T;
create table g_$T (a int, b int not null, c varchar (200), primary key (b)) partition by hash (b) partitions 3;
create index i_g_$T on g_$T (a, b);
insert into g_$T select null, rownum, repeat ('x', 150) from db_class x, db_class y, db_class z limit 60000;
set trace on;
${Q//@/g_$T};
show trace;
set trace off;"; done; done; echo "drop table g_$T;"; } > $O/$T.sql
  sed 's/timeout 60/timeout 110/' $S/q.sh > $O/q$T.sh; bash $O/q$T.sh $L $DB $O/$T.sql > $O/$T.out
  awk '/Result of SELECT/{r=""} /^ *\(?.*(max|count) ?\(/&&!/SELECT/{h=$0} /^( +(NULL|[0-9]+)){2,} *$/{$1=$1;v=$0} /parallel workers:|noscan|heap time/{t=t" "$0} /^=== <Result.*Line/{n++} /row selected.*/{ if(t!=""){match(t,/parallel workers: [0-9]+/); w=(RSTART?substr(t,RSTART,RLENGTH):"serial"); match(t,/readrows: [0-9]+/); print v" | "w" | "substr(t,RSTART,RLENGTH); t=""}}' $O/$T.out > $O/$T.res
}
half A "select /*+ PARALLEL (4) */ max (a), count (b) from @" "select /*+ PARALLEL (4) */ max (a), min (b), max (b) from @" &
half B "select /*+ PARALLEL (4) */ max (a), count (c) from @" "select /*+ PARALLEL (4) */ max (a), min (b), max (b), count (*) from @" &
wait
for T in A B; do paste -d'#' <(/usr/bin/grep '^select' $O/$T.sql) $O/$T.res; echo "err $(/usr/bin/grep -c ERROR $O/$T.out)"; done
