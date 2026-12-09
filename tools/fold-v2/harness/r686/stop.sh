#!/bin/bash
# stop.sh <install>
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r686
. $H/env.sh "$1"
bash $CTL stop $DB > $R686/$TAG.stop.out 2>&1
/usr/bin/grep -E '^(RESULT|MASTER)' $R686/$TAG.stop.out
