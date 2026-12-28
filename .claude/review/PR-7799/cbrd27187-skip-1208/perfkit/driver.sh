#!/usr/bin/env bash
# driver.sh <dev sha12> <pr sha12>: correctness probes, then two interleaved repetitions of the timing set at
# parallelism 4 and 1 (rep 1 develop first, rep 2 PR first); every query gets its own server start (cold, then warm)
set -u
D=$1 P=$2
u() { bash "$RUN/perfkit/unit.sh" "$@"; }
QS="q2 q2skip q13 q13nlnp q13skip o1 o1skip o2 o2skip l1 l1skip l2 l2skip"
echo "BEGIN $(date '+%F %T') cpus=$(nproc) load=[$(cut -d' ' -f1-3 /proc/loadavg)]"
u "$P" pr 4 probe ps1 a
u "$P" pr 4 probe ps1skip a b c
u "$P" pr 4 probe ps1skipnp a b
u "$P" pr 4 probe ps1lim a
u "$P" pr 4 probe lp1skip a b
u "$P" pr 4 probe lp1skipnp a
u "$D" dev 4 probe ps1 a
u "$D" dev 4 probe ps1lim a b
u "$D" dev 4 probe lp1skip a
u "$D" dev 4 probe ps1olim a b
u "$P" pr 4 probe ps1olim a
echo "PROBES DONE $(date '+%F %T')"
for rep in 1 2; do
  for p in 4 1; do
    for q in $QS; do
      if [ $rep = 1 ]; then u "$D" dev $p t$rep-p$p $q cold warm; u "$P" pr $p t$rep-p$p $q cold warm
      else u "$P" pr $p t$rep-p$p $q cold warm; u "$D" dev $p t$rep-p$p $q cold warm; fi
    done
    echo "BLOCK DONE rep=$rep p=$p $(date '+%F %T')"
  done
done
echo "DRIVER DONE $(date '+%F %T')"
