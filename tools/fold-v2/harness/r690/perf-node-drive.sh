#!/bin/bash
# perf-node-drive.sh <minutes>: workspace #690 on a perf server — reserve, push the fold before the fix (base) and
# after it (head), load YCSB once with base, then C and A, 2 rounds, the two builds interleaved (order swapped in
# round 2), then one profiled C run per build; pull and release. Stops starting runs at 21:40.
# RESULT / PERF lines into scratch/ws690/perf-node-results.txt.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/ws690; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$D/perf-node-results.txt; mkdir -p $D/perf-node
cd $WS || exit 2
$S reserve ${1:?minutes} > $D/perf-node/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
declare -A SHA
for l in base head; do
  i=$D/push/CUBRID-$l
  SHA[$l]=$($S push $R $i 2>&1 | tee $D/perf-node/push-$l.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
  echo "PUSH $l sha=${SHA[$l]} GCC: $(strings -a $i/lib/libcubrid.so.11.5 | /usr/bin/grep '^GCC: ' | sort -u | tr '\n' ';')" | tee -a $OUTF
  [ -n "${SHA[$l]}" ] || { echo "PUSH FAILED $l"; $S release $R; exit 4; }
done
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/perf-hook.sh" < $H/r690/perf-hook.sh
echo "kit local $(sha256sum < $H/m662/ycsb-node.sh | cut -c1-12) $(sha256sum < $H/r690/perf-hook.sh | cut -c1-12) remote $(ssh cubrid@$N "cd /home/cubrid/perf-runs/$R && sha256sum < ycsb-node.sh | cut -c1-12; sha256sum < perf-hook.sh | cut -c1-12" | tr '\n' ' ')" | tee -a $OUTF
$S exec $R ${SHA[base]} 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|PRISTINE|ABORT)' | tee -a $OUTF
run() { # side workload round [env]
  [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time ($1 $2 $3)" | tee -a $OUTF; return 1; }
  $S exec $R ${SHA[$1]} "FOLD=1 ${4:-} bash ../ycsb-node.sh run $1 $2 $3" > $D/perf-node/ycsb-$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT)' $D/perf-node/ycsb-$1-$2-$3.exec | tee -a $OUTF
}
for n in 1 2; do
  for w in C A; do
    if [ $n = 2 ]; then order="head base"; else order="base head"; fi
    for l in $order; do run $l $w $n || break 3; done
  done
done
for l in base head; do
  run $l C p "HOOK=../perf-hook.sh" || break
  echo "PERF $l C: $($S exec $R ${SHA[$l]} "cat $l-C-p.perf-grep.txt; echo ---; head -8 $l-C-p.perf-flat.txt" 2>&1 | /usr/bin/grep -E '%' | sed -E 's/ +/ /g' | cut -c1-110 | tr '\n' '|')" | tee -a $OUTF
done
$S release $R > $D/perf-node/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node/release.out | tee -a $OUTF
echo "PERF NODE DONE $(date +%T)"
