#!/bin/bash
# probe2.sh <lab> <sqlfile>: run the file on the CS server while statdump watches (-i 1), print the read-ahead and
# ioread deltas it reports
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
L=$1
cx $L bash $CTL start radb > /dev/null 2>&1
cx $L timeout -s INT 12 cubrid statdump -i 1 -c -s Num_data_page radb > $S/cs/out/statdump-$L.txt 2>&1 &
sleep 2
cx $L csql -u dba -i $2 radb 2>&1 | /usr/bin/grep -E "^ +[0-9]+ *$" | tr -s ' \n' ' '; echo
wait
cx $L bash $CTL stop radb 2>&1 | /usr/bin/grep -E "RESULT|MASTER"
/usr/bin/grep -E "Num_data_page_read_ahead|Num_data_page_ioreads " $S/cs/out/statdump-$L.txt | tail -2
