#!/bin/bash
# burst.sh <install> <tag>: on a server started by setup.sh (2 CPUs, 2 slots), 8 sessions run 300 short statements
# each at once, so requests queue, are woken without a slot and try again. OBS: every statement ran, no error,
# the slots are back at 2.
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
. $R685/env.sh "$1"; O=$R685/out-$2-E8; mkdir -p $O
for n in $(seq 1 300); do echo "select count(*) from t where id >= 1;"; done > $O/q.sql
s=$(date +%s%N)
for i in 1 2 3 4 5 6 7 8; do csql -u dba $DB -i $O/q.sql > $O/s$i.out 2>&1 & done; wait
ms=$(( ($(date +%s%N) - s) / 1000000 ))
rows=$(cat $O/s?.out | /usr/bin/grep -c -E '^ +3$'); errs=$(cat $O/s?.out | /usr/bin/grep -c ERROR); sleep 3
tot=$(cubrid statdump $DB 2>/dev/null | /usr/bin/grep -E 'Num_request_concurrency_total ' | tr -dc '0-9')
[ "$rows" = 2400 ] && [ "$errs" = 0 ] && echo "OBS E8 2400 statements of 8 sessions on 2 slots ran ok" || echo "OBS E8 2400 statements of 8 sessions on 2 slots ran FAIL"
[ "$tot" = 2 ] && echo "OBS E8 slots are back afterwards ok" || echo "OBS E8 slots are back afterwards FAIL"
echo "INFO E8 rows=$rows errors=$errs ms=$ms slots_after=$tot"
