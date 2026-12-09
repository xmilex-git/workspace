#!/bin/bash
# perf-node-q.sh <minutes>: #685 on a perf server with the pre-wait prototype library (one build): 100 clients, 48
# slots, YCSB C and A for several pre-wait lengths (CUBRID_SLOT_PREWAIT_USEC; 0 = the committed behavior), timed
# runs with no profiler, then context-switch stack samples of two settings. Output: perf-node-q.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-q.txt; mkdir -p $D/perf-node-q
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node-q/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-q/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-q/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-q/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
SHA=$($S push $R $D/push/CUBRID-proto 2>&1 | tee $D/perf-node-q/push.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
[ -n "$SHA" ] || { echo "PUSH FAILED"; $S release $R; exit 4; }
echo "PUSH proto sha=$SHA" | tee -a $OUTF
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
for f in slots-hook.sh cs-hook.sh; do ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/$f" < $D/$f; done
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
$S exec $R $SHA 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|ABORT)' | cut -c1-110 | tee -a $OUTF
run() { # usec workload round hook
  [ "$(date +%H%M)" -lt 2140 ] || return 1
  local l=q$1 x=${4:-slots}
  $S exec $R $SHA "export CUBRID_SLOT_PREWAIT_USEC=$1; FOLD=1 HOOK=../$x-hook.sh bash ../ycsb-node.sh run $l $2 $3; echo HOOK \$(cat $l-$2-$3.$x.txt | tr '\n' ';')" > $D/perf-node-q/ycsb-$l-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT|HOOK)' $D/perf-node-q/ycsb-$l-$2-$3.exec | tr ';' '\n' | tee -a $OUTF
}
for q in ${QS:-0 2000 8000 500 32000}; do run $q C 1; done
for q in ${QA:-0 2000 8000}; do run $q A 1; done
for q in ${QD:-0 2000}; do run $q C cs cs; done
$S release $R > $D/perf-node-q/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-q/release.out | tee -a $OUTF
