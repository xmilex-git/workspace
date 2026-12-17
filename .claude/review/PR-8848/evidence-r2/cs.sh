#!/bin/bash
# cs.sh: optdebug CS differential, base vs head (16M buffer, serial): the r1 correctness queries alone, head with the
# read-ahead off, and both again under a concurrent UPDATE loop; Num_data_page_read_ahead delta per run
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
CTL=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
Q=/home/cubrid/dev/workspace/.claude/review/PR-8848/evidence/correctness-queries.sql
OUT=$S/cs/out; mkdir -p $OUT $S/t/b $S/t/h
{ echo "SET SYSTEM PARAMETERS 'oos_read_ahead_pages=0';"; cat $Q; } > $OUT/q-off.sql
# inline VAR=x (not env -i: ~/.local/bin/env shadows /usr/bin/env on this host)
cx() { lab=$1; shift; (cd $S/db/$lab-debug/radb && CUBRID=$S/cs/$lab PATH=$S/cs/$lab/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/cs/$lab/lib CUBRID_DATABASES=$S/db/$lab-debug CUBRID_TMP=$S/t/${lab:0:1} "$@"); }
ra() { cx $1 cubrid statdump radb 2>&1 | awk '/Num_data_page_read_ahead/{print $3}'; }
run() { lab=$1 file=$2 tag=$3
  a=$(ra $lab)
  cx $lab csql -u dba -i $file radb > $OUT/res-$tag.txt 2>&1
  echo "$tag read_ahead_pages=$(( $(ra $lab) - a )) lines=$(wc -l < $OUT/res-$tag.txt)"
}
writer() { lab=$1 n=$2
  printf 'UPDATE t SET tag = tag WHERE MOD(id, 3) = 0;\nCOMMIT;\n%.0s' $(seq 1 $n) > $OUT/w.sql
  cx $lab csql -u dba -i $OUT/w.sql radb > $OUT/w-$lab.txt 2>&1
}
for lab in base head; do cx $lab bash $CTL start radb; done
run base $Q base; run head $Q head; run head $OUT/q-off.sql head-off
for lab in base head; do writer $lab 400 & done
sleep 1; for k in 1 2 3; do run base $Q base-conc$k; run head $Q head-conc$k; done; wait
echo "writer rows: base $(grep -c 'rows affected' $OUT/w-base.txt) head $(grep -c 'rows affected' $OUT/w-head.txt)"
for lab in base head; do cx $lab bash $CTL stop radb; done
