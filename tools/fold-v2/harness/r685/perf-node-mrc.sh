#!/bin/bash
# perf-node-mrc.sh <minutes>: #685 on a perf server, the build with the slot (head), 100 clients, with
# max_request_concurrency=100 (no request waits for a slot) against the default 48: YCSB C and A, 2 rounds,
# interleaved. Output: perf-node-mrc.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-mrc.txt; mkdir -p $D/perf-node-m
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node-m/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-m/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-m/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-m/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
SHA=$($S push $R $D/push/CUBRID-head 2>&1 | tee $D/perf-node-m/push.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
[ -n "$SHA" ] || { echo "PUSH FAILED"; $S release $R; exit 4; }
echo "PUSH head sha=$SHA" | tee -a $OUTF
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/slots-hook.sh" < $D/slots-hook.sh
$S exec $R $SHA 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|ABORT)' | cut -c1-110 | tee -a $OUTF
run() { # label(mrc100|mrc48) workload round
  local c='sed -i "/^max_request_concurrency=/d" $CUBRID/conf/cubrid.conf;'
  [ $1 = mrc100 ] && c="$c echo max_request_concurrency=100 >> \$CUBRID/conf/cubrid.conf;"
  $S exec $R $SHA "$c FOLD=1 HOOK=../slots-hook.sh bash ../ycsb-node.sh run $1 $2 $3; echo SLOTS \$(cat $1-$2-$3.slots.txt)" > $D/perf-node-m/ycsb-$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT|SLOTS)' $D/perf-node-m/ycsb-$1-$2-$3.exec | tee -a $OUTF
}
run mrc100 C 1; run mrc48 C 1; run mrc100 A 1; run mrc48 A 1; run mrc48 C 2; run mrc100 C 2; run mrc48 A 2; run mrc100 A 2
$S release $R > $D/perf-node-m/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-m/release.out | tee -a $OUTF
