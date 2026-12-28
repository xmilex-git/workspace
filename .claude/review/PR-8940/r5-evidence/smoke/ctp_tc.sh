#!/bin/bash
# TC #5446 (tc/pr-8940 4e405a74e2) on develop 9506a1b8e2 optdebug CI and head 634c3d7ee4 optdebug local
cd /home/cubrid/dev/workspace
S=.git_ignored_dir/scratch/pr8940
BUILD=$PWD/$S/runtime/base-debug/CUBRID PR=8940 CTP_HANG_SECS=900 CTP_KEEP_COPIES=1 just ctp shell _40_guava/cbrd_28349 > $S/r4/out/ctp-tc-base2.log 2>&1 &
BUILD=/home/cubrid/optdebug/CUBRID-PR8940 PR=8940 CTP_HANG_SECS=900 CTP_KEEP_COPIES=1 just ctp shell _40_guava/cbrd_28349 > $S/r4/out/ctp-tc-head2.log 2>&1 &
wait
for l in base head; do echo "== $l"; grep -E "testcases:|OK|NOK|verdict|run dir|out:" $S/r4/out/ctp-tc-${l}2.log | grep -v provenance | tail -8; done
