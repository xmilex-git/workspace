#!/bin/bash
# perf-node-proto.sh <minutes>: #685 unit comparison on a perf server with ONE build (the prototype library): the slot
# per server request (srv, env unset = the committed behavior) against the slot over a driver request's function
# (drv, CUBRID_FOLD_SLOT_PER_DRIVER_REQUEST=1). YCSB C 2 rounds, A 1 round, interleaved. Output: perf-node-proto.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-proto.txt; mkdir -p $D/perf-node-x
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node-x/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-x/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-x/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-x/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
SHA=$($S push $R $D/push/CUBRID-proto 2>&1 | tee $D/perf-node-x/push.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
[ -n "$SHA" ] || { echo "PUSH FAILED"; $S release $R; exit 4; }
echo "PUSH proto sha=$SHA" | tee -a $OUTF
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/perf-hook.sh" < $D/perf-hook.sh
$S exec $R $SHA 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|ABORT)' | cut -c1-110 | tee -a $OUTF
run() { # label workload round
  local e=""; [ $1 = drv ] && e="export CUBRID_FOLD_SLOT_PER_DRIVER_REQUEST=1;"
  $S exec $R $SHA "$e FOLD=1 HOOK=../perf-hook.sh bash ../ycsb-node.sh run $1 $2 $3" > $D/perf-node-x/ycsb-$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT)' $D/perf-node-x/ycsb-$1-$2-$3.exec | tee -a $OUTF
  $S exec $R $SHA "cat $1-$2-$3.ctx1.txt $1-$2-$3.ctx2.txt; grep busy $1-$2-$3.slots.txt" 2>&1 | /usr/bin/grep -E 'ctx|busy' | tr '\n' ';' | sed "s/^/CTX $1 $2 $3: /" | tee -a $OUTF; echo | tee -a $OUTF
}
run srv C 1; run drv C 1; run drv C 2; run srv C 2; run srv A 1; run drv A 1
$S release $R > $D/perf-node-x/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-x/release.out | tee -a $OUTF
