DB=u2perf
cubrid server start $DB > $OUT/start.out 2>&1 || { echo ABORT; exit 2; }
pid=$(pgrep -u cubrid -x cub_server | while read p; do [ "$(readlink /proc/$p/exe)" = "$CUBRID/bin/cub_server" ] && echo $p; done | head -1)
mkdir -p $OUT/ulp
for ev in instructions:u cycles:u; do
  rm -f $OUT/ulp/*; D=$OUT/ev-$TAG.data
  if [ $TAG = before ]; then
    perf record --no-buildid-cache -e $ev -c 1000003 -o $D -- cub_admin unloaddb -C -O $OUT/ulp -d $DB > $OUT/cmd.out 2>&1
  else
    perf record --no-buildid-cache -e $ev -c 1000003 -o $D -p $pid > $OUT/perf-rec.out 2>&1 &
    PP=$!; sleep 1
    cub_admin unloaddb -C -O $OUT/ulp -d $DB > $OUT/cmd.out 2>&1
    kill -INT $PP; wait $PP 2>/dev/null
  fi
  perf script -i $D -F tid,ip,sym 2>/dev/null | awk '{print $1, $3}' > $OUT/ev-$TAG.txt
  ext=$(awk '$2 == "unload_printer" {c[$1]++} END {for (t in c) print c[t], t}' $OUT/ev-$TAG.txt | sort -rn | head -1 | awk '{print $2}')
  awk '{c[$1]++} END {for (t in c) print c[t], t}' $OUT/ev-$TAG.txt | sort -rn | head -4 | sed "s/^/$TAG $ev THREADS /"
  echo "$TAG $ev EXT $ext $(awk -v e=$ext '$1 == e' $OUT/ev-$TAG.txt | wc -l)"
  awk -v e=$ext '$1 == e {c[$2]++} END {for (s in c) print c[s], s}' $OUT/ev-$TAG.txt | sort -rn | head -60 | sed "s/^/$TAG $ev SYM /"
done
cubrid server stop $DB > $OUT/stop.out 2>&1
