#!/bin/bash
# probe3.sh: SHOW TRACE of one statement on a fresh CS server (16M buffer): base, head, head with the read-ahead off
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
Q="$1"
printf "SET TRACE ON;\n%s\nSHOW TRACE;\n" "$Q" > $S/cs/out/p3-on.sql
printf "SET SYSTEM PARAMETERS 'oos_read_ahead_pages=0';\nSET TRACE ON;\n%s\nSHOW TRACE;\n" "$Q" > $S/cs/out/p3-off.sql
for c in "base on" "head on" "head off"; do set -- $c
  cx $1 bash $CTL start radb > /dev/null 2>&1
  echo "== $1 $2: $(cx $1 csql -u dba -i $S/cs/out/p3-$2.sql radb 2>&1 | /usr/bin/grep -E '^ +[0-9]+ *$|SCAN \(table' | tr -s ' \n' ' ')"
  cx $1 bash $CTL stop radb > /dev/null 2>&1
done
