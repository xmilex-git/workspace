#!/usr/bin/env bash
# unit.sh <sha12> <label> <parallelism> <tag> <q> <run>...: start that install's server on the shared SF10 DB with the
# given parallelism (the push's standard conf otherwise), run q once per run name (the first after the start is cold),
# print one R line per run, stop the server and the install's master
set -u
sha=$1 label=$2 p=$3 tag=$4 q=$5; shift 5
K=$RUN/perfkit I=$RUN/install-$sha O=$OUT/$tag
export CUBRID=$I CUBRID_DATABASES=$RUN/databases CUBRID_TMP=$RUN/tmp
export PATH=$I/bin:$PATH LD_LIBRARY_PATH=$I/lib:$I/cci/lib
mkdir -p "$O"
conf=$I/conf/cubrid.conf
sed -i "s/^parallelism=.*/parallelism=$p/" "$conf"
grep -q "^parallelism=$p\$" "$conf" || { echo "CONF FAIL $label $p"; exit 3; }
sda() { awk '$3=="sda"{print $6, $10}' /proc/diskstats; }
cubrid server start tpch_sf10 > "$O/$q.$label.start" 2>&1 < /dev/null || { echo "START FAIL $tag $q $label"; tail -3 "$O/$q.$label.start"; }
for r in "$@"; do
  f=$O/$q.$label.$r.out
  read -r r0 w0 < <(sda); t0=$(date +%s.%N)
  timeout 3600 csql -C -u dba tpch_sf10 -i "$K/q/$q.run" > "$f" 2>&1 < /dev/null; rc=$?
  t1=$(date +%s.%N); read -r r1 w1 < <(sda)
  res=$(awk '/<Result of SELECT Command/{n++} n==1 && /^ *-?[0-9]/ && !/selected/{print} /rows? selected/{if(n==1) exit}' "$f")
  md5=$(printf '%s\n' "$res" | md5sum | cut -c1-8); first=$(printf '%s\n' "$res" | head -1 | tr -s ' ')
  io=$(grep -o 'ioread: [0-9]*' "$f" | awk '{if($2>m)m=$2} END{print m+0}')
  gby=$(grep -o 'GROUPBY ([^)]*hash: [a-z]*, sort: [a-z]*' "$f" | sed -E 's/.*hash: ([a-z]*), sort: ([a-z]*)/\1\/\2/' | tr '\n' ',')
  px=$(grep -o 'parallel workers: [0-9]*' "$f" | awk '{print $3}' | tr '\n' ',')
  echo "R tag=$tag q=$q b=$label p=$p run=$r wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f", b-a}') rc=$rc io=$io gby=$gby px=$px res=$md5 first=[$first] load=[$(cut -d' ' -f1-3 /proc/loadavg)] sdaR=$(( (r1-r0)/2048 ))MB sdaW=$(( (w1-w0)/2048 ))MB"
done
cubrid server stop tpch_sf10 > "$O/$q.$label.stop" 2>&1 < /dev/null
for d in /proc/[0-9]*; do e=$(readlink "$d/exe" 2>/dev/null) || continue; case $e in "$I"/*) kill -TERM "${d#/proc/}" 2>/dev/null;; esac; done
for i in $(seq 60); do left=0; for d in /proc/[0-9]*; do e=$(readlink "$d/exe" 2>/dev/null) || continue; case $e in "$I"/*) left=1;; esac; done; [ $left = 0 ] && break; sleep 1; done
[ $left = 0 ] || echo "LEFTOVER $label after stop"
