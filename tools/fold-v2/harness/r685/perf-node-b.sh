#!/bin/bash
# perf-node-b.sh <minutes>: #685 on a perf server with the prototype library (one build): 100 clients, 48 slots,
# YCSB C and A, interleaved rounds over the settings in BS: pN = pre-wait N usec (CUBRID_SLOT_PREWAIT_USEC; p0 = the
# committed behavior), hN = wake-and-retry with direct handoff to a waiter older than N usec
# (CUBRID_SLOT_HANDOFF_AGE_USEC), yN = N yields of the CPU before a request queues (CUBRID_SLOT_YIELDS). Which of
# them a pushed library reads depends on its build. Timed runs with no profiler. Output: perf-node-b.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-b.txt; mkdir -p $D/perf-node-b
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node-b/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-b/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-b/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-b/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
SHA=$($S push $R $D/push/CUBRID-proto 2>&1 | tee $D/perf-node-b/push.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
[ -n "$SHA" ] || { echo "PUSH FAILED"; $S release $R; exit 4; }
echo "PUSH proto sha=$SHA" | tee -a $OUTF
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/slots-hook.sh" < $D/slots-hook.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
$S exec $R $SHA 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|ABORT)' | cut -c1-110 | tee -a $OUTF
run() { # setting workload round
  [ "$(date +%H%M)" -lt 2140 ] || return 1
  local l=$1 e
  case $1 in p*) e="export CUBRID_SLOT_PREWAIT_USEC=${1#p}";; h*) e="export CUBRID_SLOT_HANDOFF_AGE_USEC=${1#h}";; y*) e="export CUBRID_SLOT_YIELDS=${1#y}";; *) return 2;; esac
  $S exec $R $SHA "$e; FOLD=1 HOOK=../slots-hook.sh bash ../ycsb-node.sh run $l $2 $3; echo HOOK \$(cat $l-$2-$3.slots.txt | tr '\n' ';') loadavg=\$(cut -d' ' -f1-3 /proc/loadavg)" > $D/perf-node-b/ycsb-$l-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT|HOOK)' $D/perf-node-b/ycsb-$l-$2-$3.exec | tr -s ';' ' ' | tee -a $OUTF
}
BS=${BS:-p0 h1000 h4000 h16000 p2000}
for w in ${WL:-C A}; do for r in ${RS:-1 2}; do for b in $BS; do run $b $w $r; done; done; done
ssh cubrid@192.168.1.248 "ps -eo comm= | sort | uniq -c | tr -s ' ' | tr '\n' ';'" 2>&1 | sed 's/^/NODE0 processes at end: /' | tee -a $OUTF; echo | tee -a $OUTF
$S release $R > $D/perf-node-b/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-b/release.out | tee -a $OUTF
