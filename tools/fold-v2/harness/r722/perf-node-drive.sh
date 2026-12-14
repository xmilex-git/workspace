#!/bin/bash
# perf-node-drive.sh <minutes> [node-ip]: workspace #722 (D8) on a perf server — reserve, push the fold before the
# request-path cuts (95e1b44083: #724) and with them (abf14f4876: D5, candidates 1 and 3), both from release copies
# made by relbuild.sh (RPATH to the copy, ldd checked; on the node exec sets LD_LIBRARY_PATH), load YCSB once with the
# before build, then C (3 rounds) and A (2 rounds) at 100 threads (m662/ycsb-node.sh: 1M rows, 120 s), the builds
# interleaved, order swapped in round 2; pull and release. Stops starting runs at 21:40.
# RESULT lines into tools/fold-v2/harness/r722/results-perf-node.txt; exec logs in scratch fold-v2/r722/perf-node.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fold-v2/r722; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; OUTF=$H/r722/results-perf-node.txt; mkdir -p $D/perf-node
declare -A INST=([before]=$D/meas/inst-fold-95e1b44083 [after]=$D/meas/inst-fold-abf14f4876)
cd $WS || exit 2
$S reserve ${1:?minutes} ${2:-} > $D/perf-node/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/perf-node/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/perf-node/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/perf-node/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') ---" | tee -a $OUTF
declare -A SHA
for l in before after; do
  i=${INST[$l]}
  SHA[$l]=$($S push $R $i 2>&1 | tee $D/perf-node/push-$l.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
  echo "PUSH $l $i sha=${SHA[$l]} GCC: $(strings -a $i/lib/libcubrid.so.11.5 | /usr/bin/grep '^GCC: ' | sort -u | tr '\n' ';')" | tee -a $OUTF
  [ -n "${SHA[$l]}" ] || { echo "PUSH FAILED $l"; $S release $R; exit 4; }
done
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/ycsb-node.sh" < $H/m662/ycsb-node.sh
echo "kit local $(sha256sum < $H/m662/ycsb-node.sh | cut -c1-12) remote $(ssh cubrid@$N "cd /home/cubrid/perf-runs/$R && sha256sum < ycsb-node.sh | cut -c1-12")" | tee -a $OUTF
$S exec $R ${SHA[before]} 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|PRISTINE|ABORT)' | tee -a $OUTF
run() { # side workload round
  [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time ($1 $2 $3)" | tee -a $OUTF; return 1; }
  $S exec $R ${SHA[$1]} "FOLD=1 bash ../ycsb-node.sh run $1 $2 $3" > $D/perf-node/ycsb-$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT)' $D/perf-node/ycsb-$1-$2-$3.exec | tee -a $OUTF
}
for n in 1 2 3; do
  for w in C A; do
    [ $n = 3 ] && [ $w = A ] && continue
    if [ $n = 2 ]; then order="after before"; else order="before after"; fi
    for l in $order; do run $l $w $n || break 3; done
  done
done
$S release $R > $D/perf-node/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/perf-node/release.out | tee -a $OUTF
echo "PERF NODE DONE $(date +%T)"
