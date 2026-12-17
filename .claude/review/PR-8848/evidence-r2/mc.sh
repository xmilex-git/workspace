#!/bin/bash
# mc.sh: memory check variant on head (use_system_malloc=yes, MALLOC_CHECK_=3 MALLOC_PERTURB_=165 in server and csql):
# the r1 correctness set alone and under the concurrent UPDATE loop; results vs base, server log scan
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
Q=/home/cubrid/dev/workspace/.claude/review/PR-8848/evidence/correctness-queries.sql
OUT=$S/cs/out
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && MALLOC_CHECK_=3 MALLOC_PERTURB_=165 CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
cx head bash $CTL start radb > /dev/null 2>&1
pid=$(pgrep -u cubrid -x cub_server -a | awk -v p="$S/cs/head" 'index($0,"radb"){print $1}' | while read p; do readlink /proc/$p/exe | grep -q "$S/cs/head" && echo $p; done)
echo "cub_server pid=$pid MALLOC_CHECK_=$(tr '\0' '\n' < /proc/$pid/environ | grep ^MALLOC_CHECK_)"
cx head timeout -s INT 30 cubrid statdump -i 1 -c -s read_ahead radb > $OUT/mc-statdump.txt 2>&1 &
sleep 2
cx head csql -u dba -i $Q radb > $OUT/res-mc.txt 2>&1
cx head csql -u dba -i $OUT/w.sql radb > $OUT/w-mc.txt 2>&1 &
sleep 1; cx head csql -u dba -i $Q radb > $OUT/res-mc-conc.txt 2>&1; wait
cx head bash $CTL stop radb 2>&1 | grep -E "RESULT|MASTER"
tail -1 $OUT/mc-statdump.txt
for t in mc mc-conc; do echo "$t diff_lines=$(diff <(grep -vE 'sec\)|^$' $OUT/res-base.txt) <(grep -vE 'sec\)|^$' $OUT/res-$t.txt) | grep -c '^[<>]')"; done
echo "writer rows: $(grep -c 'rows affected' $OUT/w-mc.txt)"
ls -t $S/cs/head/log/server/ | head -2
grep -ciE "assert|internal error|corrupt|double free|malloc" $S/cs/head/log/server/radb_*.err | tail -3
