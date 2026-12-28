#!/bin/bash
# ins.sh <label>: user instructions of one serial SA run per shape over big (1.6M rows), the empty session taken off
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; L=$1
run () { rm -f $R/ins/$L.$2.stat $R/ins/$L.$2.out; printf "%s\n" "$1" > $R/ins/$L.$2.sql; bash $R/up.sh $L perf stat -x, -e instructions:u -o $R/ins/$L.$2.stat ${PRE:+/usr/bin/env LD_PRELOAD=$PRE:$R/runtime/head-release/CUBRID/lib/libcubridsa.so.11.5} csql -S -u dba r9408 -i $R/ins/$L.$2.sql > $R/ins/$L.$2.out 2>&1; awk -F, '/instructions/{print $1}' $R/ins/$L.$2.stat; }
e=$(run "select 1;" empty)
i=0
while IFS='|' read -r w u; do i=$((i+1)); n=$(run "prepare q from 'select count(*) from big where $w'; execute q using $u;" $i); echo "$L | $w | $u | $(( (n - e) / 1600000 )) ins/row | $(/usr/bin/grep -E '^ +[0-9]+$' $R/ins/$L.$i.out | tr -d ' ')"; done < $R/ins/shapes
