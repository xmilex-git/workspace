#!/bin/bash
# probe5.sh <lab> [off]: the r1 correctness set in one session on a fresh CS server (16M buffer), top-level
# fetch/ioread of each query from SHOW TRACE
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
Q=/home/cubrid/dev/workspace/.claude/review/PR-8848/evidence/correctness-queries.sql
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
L=$1
{ [ "$2" = off ] && echo "SET SYSTEM PARAMETERS 'oos_read_ahead_pages=0';"; echo "SET TRACE ON;"; while IFS= read -r q; do echo "$q"; echo "SHOW TRACE;"; done < $Q; } > $S/cs/out/p5-$L$2.sql
cx $L bash $CTL start radb > /dev/null 2>&1
cx $L csql -u dba -i $S/cs/out/p5-$L$2.sql radb 2>&1 | /usr/bin/grep -oE '^  (SELECT|BUILDLIST|BUILDVALUE) \(time[^)]*\)' | /usr/bin/grep -oE 'ioread: [0-9]+' | awk '{printf "%s ", $2; s+=$2} END{print "| sum", s}'
cx $L bash $CTL stop radb > /dev/null 2>&1
