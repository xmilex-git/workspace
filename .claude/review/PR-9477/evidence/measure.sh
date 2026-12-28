#!/bin/bash
# instructions of three UPDATEs per 50,000 rows with a preloaded locator_sr.o; pr = control, fix = proposal
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9477; I=$S/runtime/head-release2/CUBRID
export CUBRID=$I CUBRID_DATABASES=$S/db/perf CUBRID_TMP=/home/cubrid/.r94b LD_LIBRARY_PATH=$I/lib CUBRID_MSG_LANG=en_US PATH=$I/bin:/usr/bin:/bin
cd $S/db/perf
for r in 1 2 3; do for a in pr fix; do for q in "x5:update x5 set c20=c20+1" "xf_other:update xf set c20=c20+1" "xf_key:update xf set c1=mod(c1,1000)+1"; do
n=$(perf stat -x, -e instructions:u -- env LD_PRELOAD=$S/fix/$a.so:$I/lib/libcubridsa.so.11.5 $I/bin/csql -S -u dba --no-auto-commit -c "${q#*:}" pf 2>&1 >$S/fix/last.out | grep instructions | cut -d, -f1); echo "$a ${q%%:*} $n $(grep -E 'ERROR|affected' $S/fix/last.out)"
done; done; done | sort -s -k2,2 -k1,1
