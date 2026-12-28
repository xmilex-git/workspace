#!/bin/bash
# usage: bash run_rec.sh <install> <label> <mutant or none> ; size probes on the instrumented build with per-record events
cd /home/cubrid/dev/workspace
INST=$1; L=$2; M=$3
O=$PWD/.git_ignored_dir/scratch/pr8940/r5/out/rec-$L; S4=.git_ignored_dir/scratch/pr8940/r5/smoke
mkdir -p $O
for p in mid_tail_probe small_probe small_probe2 word_probe2 size_ab size_null hm_probe hm2_probe r5_probe; do
  : > $O/$p.trace
  if [ "$M" = none ]; then
    CUBRID_TLA_TRACE=$O/$p.trace timeout 2400 bash $S4/$p.sh $INST $L > $O/$p.out 2>&1
  else
    CUBRID_TLA_TRACE=$O/$p.trace CUBRID_TLA_MUTANT=$M timeout 2400 bash $S4/$p.sh $INST $L > $O/$p.out 2>&1
  fi
done
grep -hE '^([BKNSWXYZ][0-9 ]|YJ|YT|R4)|^md5' $O/*.out | sed "s/^/$L  /"
