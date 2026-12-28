#!/bin/bash
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
for l in dev-release head-release; do bash $S/srv.sh $l start; bash $S/q.sh $l $S/repro.sql > $S/repro.$l.out; bash $S/q.sh $l $S/par.sql > $S/par.$l.out; bash $S/srv.sh $l stop; done
C=$S/runtime/head-debug/CUBRID/conf/cubrid.conf; cp $C $S/conf.keep; echo use_system_malloc=yes >> $C
export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
bash $S/srv.sh head-debug start
strip () { sed -E 's/\([0-9.]+ sec\)( Committed\. \([0-9.]+ sec\))?//g'; }
for f in p5 p6 tc; do bash $S/q.sh head-debug $S/$f.sql | strip > $S/$f.mem.out & done; wait
bash $S/up.sh head-debug cubrid paramdump -C r9408 | /usr/bin/grep use_system_malloc
bash $S/srv.sh head-debug stop; cp $S/conf.keep $C
for f in p5 p6 tc; do echo "$f mem diff $(diff $S/$f.dev-debug.out $S/$f.mem.out | /usr/bin/grep -c '^[<>]') lines $(wc -l < $S/$f.mem.out)"; done
find $S/runtime -name 'core*' -type f -newer $S/p6.sql | head
