#!/bin/bash
# perf-node-drive.sh <minutes> [node-ip]: workspace #684 fastpath A/B on a perf server — reserve, push the fold without
# the weak class lock fastpath (base: ~/release/CUBRID-fp684-base) and with it (head: ~/release/CUBRID-fp684), load
# YCSB (1M rows) and TPC-C (WH warehouses) once with the base build, then ROUNDS rounds of YCSB C, YCSB A (100 threads,
# 120 s, m662/ycsb-node.sh) and TPC-C (tpcc-node.sh: NT terminals, no think time, 30 s ramp-up + 150 s measured),
# DIRECT_HANDOFF=ON, the builds interleaved and their order swapped every round; pull and release.
# WL="C A TPCC" picks the workloads. Stops starting runs at 21:40.
# RESULT lines into tools/fold-v2/harness/fp684/perf/results-perf-node.txt; exec logs in scratch fp684/perf-node.
WS=/home/cubrid/dev/workspace; D=$WS/.git_ignored_dir/scratch/fp684/perf-node; S=$WS/.agents/skills/cubrid-perf-server/scripts/perfsrv.sh
H=$WS/tools/fold-v2/harness; P=$H/fp684/perf; OUTF=$P/results-perf-node.txt; mkdir -p $D
declare -A INST=([base]=/home/cubrid/release/CUBRID-fp684-base [head]=/home/cubrid/release/CUBRID-fp684)
WL=${WL:-C A TPCC}; ROUNDS=${ROUNDS:-3}
cd $WS || exit 2
$S reserve ${1:?minutes} ${2:-} > $D/reserve.out 2>&1
R=$(/usr/bin/grep -oE 'RUN=[^ ]+' $D/reserve.out | cut -d= -f2); N=$(/usr/bin/grep -oE 'NODE=[^ ]+' $D/reserve.out | cut -d= -f2)
[ -n "$R" ] && [ -n "$N" ] || { echo "NO RESERVATION"; cat $D/reserve.out; exit 3; }
echo "# --- run $R node $N $(date '+%F %T') WL=[$WL] ROUNDS=$ROUNDS ---" | tee -a $OUTF
declare -A SHA
for l in base head; do
  i=${INST[$l]}
  SHA[$l]=$($S push $R $i 2>&1 | tee $D/push-$l.out | /usr/bin/grep -oE '^SHA=[0-9a-f]+' | cut -d= -f2)
  echo "PUSH $l $i sha=${SHA[$l]} lock_fp_try_grant=$(strings -a $i/lib/libcubrid.so.11.5 | /usr/bin/grep -c "^lock_fp_try_grant$") GCC: $(strings -a $i/lib/libcubrid.so.11.5 | /usr/bin/grep '^GCC: ' | sort -u | tr '\n' ';')" | tee -a $OUTF
  [ -n "${SHA[$l]}" ] || { echo "PUSH FAILED $l"; $S release $R; exit 4; }
done
tar -C $HOME/dev/cubrid-perftools-internal/ycsb -cf - ycsb | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
tar -C $WS/.git_ignored_dir/scratch/fp684/tpcc -cf - benchmarksql/dist benchmarksql/lib benchmarksql/run benchmarksql/load/load benchmarksql/load/create.sql benchmarksql/load/index.sql \
  | ssh cubrid@$N "tar -C /home/cubrid/perf-runs/$R -xf -"
for f in $H/m662/ycsb-node.sh $P/tpcc-node.sh; do
  b=$(basename $f); ssh cubrid@$N "cat > /home/cubrid/perf-runs/$R/$b" < $f
  echo "kit $b local $(sha256sum < $f | cut -c1-12) remote $(ssh cubrid@$N "cd /home/cubrid/perf-runs/$R && sha256sum < $b | cut -c1-12")" | tee -a $OUTF
done
case " $WL " in *" C "*|*" A "*) $S exec $R ${SHA[base]} 'bash ../ycsb-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|PRISTINE|ABORT)' | tee -a $OUTF;; esac
case " $WL " in *" TPCC "*) $S exec $R ${SHA[base]} 'bash ../tpcc-node.sh load' 2>&1 | /usr/bin/grep -E '^(LOAD|PRISTINE|ABORT)' | tee -a $OUTF;; esac
run() { # side workload round
  [ "$(date +%H%M)" -lt 2140 ] || { echo "STOP: time ($1 $2 $3)" | tee -a $OUTF; return 1; }
  if [ $2 = TPCC ]; then cmd="bash ../tpcc-node.sh run $1 $3"; else cmd="FOLD=1 bash ../ycsb-node.sh run $1 $2 $3"; fi
  $S exec $R ${SHA[$1]} "$cmd" > $D/$1-$2-$3.exec 2>&1
  /usr/bin/grep -E '^(RESULT|ABORT)' $D/$1-$2-$3.exec | sed "s/\$/ $(date +%T)/" | tee -a $OUTF
}
for n in $(seq 1 $ROUNDS); do
  for w in $WL; do
    if [ $((n % 2)) = 0 ]; then order="head base"; else order="base head"; fi
    for l in $order; do run $l $w $n || break 3; done
  done
done
$S release $R > $D/release.out 2>&1; /usr/bin/grep -E 'RELEASED|CLEANUP' $D/release.out | tee -a $OUTF
echo "PERF NODE DONE $(date +%T)"
