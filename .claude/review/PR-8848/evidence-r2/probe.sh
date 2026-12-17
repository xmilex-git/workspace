#!/bin/bash
# probe.sh: does the head CS server hint pages? statdump around one OOS query, trace of the same query
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
cx head bash $CTL start radb > /dev/null 2>&1
printf "SET TRACE ON;\nSELECT COUNT(*) FROM t_oos WHERE doc = CAST(REPEAT(X'AA', 5000) AS BIT VARYING);\nSHOW TRACE;\n" > $S/cs/out/probe.sql
cx head cubrid statdump radb 2>&1 | /usr/bin/grep -E "Num_data_page_read_ahead|Num_data_page_ioreads " 
cx head csql -u dba -i $S/cs/out/probe.sql radb 2>&1 | /usr/bin/grep -E "^ +[0-9]+ *$|SCAN|ioread|fetch" | head -8
cx head cubrid statdump radb 2>&1 | /usr/bin/grep -E "Num_data_page_read_ahead|Num_data_page_ioreads "
cx head bash $CTL stop radb 2>&1 | /usr/bin/grep -E "RESULT|MASTER"
