DB=u2perf
cubrid server start $DB > $OUT/start.out 2>&1 || { echo ABORT; exit 2; }
pid=$(pgrep -u cubrid -x cub_server | while read p; do [ "$(readlink /proc/$p/exe)" = "$CUBRID/bin/cub_server" ] && echo $p; done | head -1)
cpu() { awk '{print $14 + $15}' /proc/$pid/stat; }
mkdir -p $OUT/ulp
for k in 1 2 3; do
  rm -f $OUT/ulp/*; c0=$(cpu); s=$(date +%s%N)
  TIMEFORMAT='%U %S'; { time cub_admin unloaddb -C -O $OUT/ulp -d $DB > $OUT/cmd.out 2>&1; } 2> $OUT/time.out; rc=$?
  ms=$(( ($(date +%s%N) - s) / 1000000 )); c1=$(cpu)
  echo "$TAG unloaddb -C -d rc=$rc $ms ms; cpu: server $(( (c1 - c0) * 10 )) ms, tool user+sys $(awk '{printf "%d", ($1 + $2) * 1000}' $OUT/time.out) ms"
done
cubrid server stop $DB > $OUT/stop.out 2>&1
