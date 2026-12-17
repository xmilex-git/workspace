#!/bin/bash
# probe4.sh: per query of the r1 correctness set, top-level SHOW TRACE fetch/ioread on a fresh CS server, base vs head
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
Q=/home/cubrid/dev/workspace/.claude/review/PR-8848/evidence/correctness-queries.sql
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
n=0
while IFS= read -r q; do n=$((n+1))
  printf "SET TRACE ON;\n%s\nSHOW TRACE;\n" "$q" > $S/cs/out/p4.sql
  line="q$n"
  for L in base head; do
    cx $L bash $CTL start radb > /dev/null 2>&1
    tr=$(cx $L csql -u dba -i $S/cs/out/p4.sql radb 2>&1 | /usr/bin/grep -m1 -oE '^  (SELECT|BUILDLIST|BUILDVALUE)[^)]*\)' | /usr/bin/grep -oE 'fetch: [0-9]+, fetch_time: [0-9]+, ioread: [0-9]+' | sed 's/fetch_time: [0-9]*, //')
    line="$line | $L $tr"
    cx $L bash $CTL stop radb > /dev/null 2>&1
  done
  echo "$line"
done < $Q
