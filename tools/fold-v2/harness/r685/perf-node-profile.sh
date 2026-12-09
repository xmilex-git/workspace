#!/bin/bash
# perf-node-profile.sh <minutes> <node ip>: one profiled YCSB C run of base and of head on a perf server (not timed
# evidence: a profile is attached). Output into perf-node-profile.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-profile.txt; mkdir -p $D/perf-node-p
cd $WS || exit 2
$S reserve ${1:?minutes} ${2:-} > $D/perf-node-p/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-p/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-p/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-p/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ${LABELS:-base head} ---" | tee -a $OUTF
declare -A SHA
for l in ${LABELS:-base head}; do
  SHA[$l]=$($S push $R $D/push/CUBRID-$l 2>&1 | tee $D/perf-node-p/push-$l.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
  [ -n "${SHA[$l]}" ] || { echo "PUSH FAILED $l"; $S release $R; exit 4; }
  first=${first:-$l}
done
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/perf-hook.sh" < $D/perf-hook.sh
$S exec $R ${SHA[$first]} 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|ABORT)' | cut -c1-120 | tee -a $OUTF
for l in ${LABELS:-base head}; do
  $S exec $R ${SHA[$l]} "FOLD=1 HOOK=../perf-hook.sh ${RUNENV:-} bash ../ycsb-node.sh run $l C p" > $D/perf-node-p/ycsb-$l.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT)' $D/perf-node-p/ycsb-$l.exec | tee -a $OUTF
  $S exec $R ${SHA[$l]} "echo VMSTAT; tail -6 $l-C-p.vmstat.txt; echo SLOTS; cat $l-C-p.slots.txt; echo CTX; cat $l-C-p.ctx1.txt $l-C-p.ctx2.txt; echo FLAT; cat $l-C-p.perf-flat.txt" 2>&1 | cut -c1-150 | sed "s/^/$l| /" | tee -a $OUTF
done
$S release $R > $D/perf-node-p/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-p/release.out | tee -a $OUTF
