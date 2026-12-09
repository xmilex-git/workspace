#!/bin/bash
# perf-node-final.sh <minutes>: as perf-node-drive.sh, head = the final build, with the slot counters (slots-hook.sh) of every run; workspace #685 on a perf server — reserve, push the fold before the concurrency slot
# (base, libcubrid of ea1f6a6393) and with it (head), load YCSB once with base, then C (3 rounds) and A (2 rounds),
# the two builds interleaved (order swapped in round 2); pull and release. Stops starting runs at 21:40.
# RESULT lines into scratch/fold-v2/r685/perf-node-final.txt. The push dirs are scratch/fold-v2/r685/push/CUBRID-{base,head}.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r685; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-final.txt; mkdir -p $D/perf-node-final
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node-final/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node-final/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node-final/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node-final/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
declare -A SHA
for l in base head; do
  i=$D/push/CUBRID-$l
  SHA[$l]=$($S push $R $i 2>&1 | tee $D/perf-node-final/push-$l.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
  echo "PUSH $l sha=${SHA[$l]} GCC: $(strings -a $i/lib/libcubrid.so.11.5 | /usr/bin/grep '^GCC: ' | sort -u | tr '\n' ';')" | tee -a $OUTF
  [ -n "${SHA[$l]}" ] || { echo "PUSH FAILED $l"; $S release $R; exit 4; }
done
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/slots-hook.sh" < $D/slots-hook.sh
echo "kit local $(sha256sum < $H/m662/ycsb-node.sh | cut -c1-12) remote $(ssh cubrid@$N "cd /home/cubrid/perf-runs/$R && sha256sum < ycsb-node.sh | cut -c1-12")" | tee -a $OUTF
$S exec $R ${SHA[base]} 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|PRISTINE|ABORT)' | tee -a $OUTF
run() { # side workload round [env]
  [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time ($1 $2 $3)" | tee -a $OUTF; return 1; }
  $S exec $R ${SHA[$1]} "FOLD=1 HOOK=../slots-hook.sh bash ../ycsb-node.sh run $1 $2 $3; echo HOOK \$(cat $1-$2-$3.slots.txt | tr '\n' ' ') loadavg=\$(cut -d' ' -f1-3 /proc/loadavg)" > $D/perf-node-final/ycsb-$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT|HOOK)' $D/perf-node-final/ycsb-$1-$2-$3.exec | tee -a $OUTF
}
for n in 1 2 3; do
  for w in C A; do
    [ $n = 3 ] && [ $w = A ] && continue
    if [ $n = 2 ]; then order="head base"; else order="base head"; fi
    for l in $order; do run $l $w $n || break 3; done
  done
done
$S release $R > $D/perf-node-final/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node-final/release.out | tee -a $OUTF
echo "PERF NODE DONE $(date +%T)"
