#!/bin/bash
# [SIDES="<side>..."] drive.sh <rounds>: #722 step 1 on THIS host — every side (default: develop 7ccb5bc867, fold
# 95e1b44083 before candidates 1-3, fold abf14f4876 after; installs from relbuild.sh / just install-copy)
# through YCSB C (1 thread, 50000 ops, holdable cursor on and off), A (1 thread, 20000), insert 100% (1 thread, 20000)
# and C (8 threads, 50000); the sides' order rotates per round. RESULT/THREAD lines go to results-local.txt.
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r722; OUT=$H/results-local.txt
read -r -a SIDES <<< "${SIDES:-dev fold-95e1b44083 fold-abf14f4876}"; NS=${#SIDES[@]}
echo "# --- drive $(date '+%F %T') rounds=$1 $(uptime) ---" >> $OUT
for n in $(seq 1 "${1:?rounds}"); do
  k=$(( (n - 1) % NS )); order=("${SIDES[@]:$k}" "${SIDES[@]:0:$k}")
  for job in "C 1 50000 1" "C 1 50000 0" "A 1 20000 1" "I 1 20000 1" "C 8 50000 1"; do
    for s in "${order[@]}"; do
      db=$s; case $s in fold-*) db=fold-803ae95ef8;; esac  # one fold database (same disk format)
      set -- $job
      DBSIDE=$db bash $H/measure.sh run $s $1 $2 $3 $n $4 2>&1 | /usr/bin/grep -E "^(RESULT|THREAD|WARN|ABORT)" >> $OUT
    done
  done
done
echo "# --- end $(date '+%F %T') ---" >> $OUT
