#!/bin/bash
# node-probe.sh <tag>: runs ON a perf server beside a measured YCSB run (HOOK of m662/ycsb-node.sh, cwd = the run's out/).
# Unprivileged evidence for "where do the slow requests wait": kernel, cgroup CPU quota and throttling, memory limit and
# reclaim, pressure stall, and per-thread run-queue delay of cub_server and the YCSB JVM over PROBE_SECS seconds.
T=${1:?tag}; D=${PROBE_DELAY:-40}; N=${PROBE_SECS:-20}; O=$PWD/$T.probe
cg=/sys/fs/cgroup
snap() {  # per-thread schedstat: tid comm run_ns wait_ns slices
  for p in $(pgrep -u "$(id -un)" 'cub_server|java|cub_cas|cub_broker'); do
    for t in /proc/$p/task/*; do echo "$p ${t##*/} $(cat $t/comm 2>/dev/null | tr ' ' '_') $(cat $t/schedstat 2>/dev/null)"; done
  done
}
cgs() { for f in cpu.max cpu.stat cpu.cfs_quota_us cpu.cfs_period_us cpu/cpu.cfs_quota_us cpu/cpu.stat cpuset.cpus.effective cpuset/cpuset.cpus memory.max memory.current memory.events memory/memory.limit_in_bytes memory/memory.usage_in_bytes memory/memory.failcnt; do [ -r $cg/$f ] && { echo "## $f"; cat $cg/$f; }; done
        for f in cpu memory io; do [ -r /proc/pressure/$f ] && { echo "## pressure/$f"; cat /proc/pressure/$f; }; done
        echo "## vmstat"; /usr/bin/grep -E '^(pgscan|pgsteal|allocstall|pgfault|pgmajfault|workingset_refault)' /proc/vmstat; }
sleep $D
{ echo "## uname"; uname -r; echo "## nproc"; nproc; /usr/bin/grep -E 'Cpus_allowed_list' /proc/self/status; echo "## sched"; cat /proc/sys/kernel/sched_latency_ns /proc/sys/kernel/sched_min_granularity_ns /proc/sys/kernel/sched_wakeup_granularity_ns 2>&1; echo "## meminfo"; head -5 /proc/meminfo; echo "## before $(date +%s.%N)"; cgs; } > $O 2>&1
snap > $O.s0; vmstat 1 $N > $O.vmstat 2>&1; snap > $O.s1
{ echo "## after $(date +%s.%N)"; cgs; } >> $O 2>&1
# per-thread delta: wait per slice (us) and totals, worst 15 by wait per slice, and group sums
join -j1 <(awk '{print $1"/"$2, $3, $4, $5, $6}' $O.s0 | sort) <(awk '{print $1"/"$2, $4, $5, $6}' $O.s1 | sort) |
  awk '{run=($6-$3)/1e6; wait=($7-$4)/1e6; sl=$8-$5; g=$2; R[g]+=run; W[g]+=wait; S[g]+=sl; C[g]++; if (sl>0) printf "T %s %s run_ms=%.0f wait_ms=%.0f slices=%d wait_per_slice_us=%.0f\n", $1, g, run, wait, sl, wait*1000/sl}
       END {for (g in R) printf "G %s threads=%d run_ms=%.0f wait_ms=%.0f slices=%d wait_per_slice_us=%.0f\n", g, C[g], R[g], W[g], S[g], (S[g]?W[g]*1000/S[g]:0)}' > $O.threads
echo "PROBE $T $(/usr/bin/grep -c '^T ' $O.threads) threads; groups: $(/usr/bin/grep '^G ' $O.threads | sort -t= -k4 -n -r | head -6 | tr '\n' ';')"
