#!/bin/bash
cd /home/cubrid/dev/workspace
D=.claude/review/PR-8940/tla/redo-diff-split; O=.git_ignored_dir/scratch/pr8940/r3
for p in wf read split; do
  TMO=2400 tools/tla/apalache-split $D RedoDiffSplitInd.apalache-$p 1/1 > $O/apa3-$p.out 2>&1 &
done
wait
for p in wf read split; do echo "$p: $(/usr/bin/grep -E '^(PASS|CTI|ERROR)' $O/apa3-$p.out | head -1 | cut -c1-260)"; done
