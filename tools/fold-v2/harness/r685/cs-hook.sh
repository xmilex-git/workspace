#!/bin/bash
# cs-hook.sh <tag>: HOOK of m662/ycsb-node.sh — 30 s into the run, sample every 200th context switch of cub_server
# with its user stack unwound by DWARF (the frame-pointer chain ends inside libpthread) for 4 s and count them by
# the kind of wait and the first two engine functions above it; then the scheduler's wakeup-to-run delay for 2 s.
T=$1; R=$(cd .. && pwd); mkdir -p $R/tmp; sleep 30
P=$(pgrep -x cub_server)
c() { grep -E "^$1" /proc/$P/task/*/status | awk '{s += $2} END {print s}'; }
v1=$(c voluntary_ctxt); n1=$(c nonvoluntary_ctxt)
perf record --no-buildid-cache -e cs -c 200 --call-graph dwarf,4096 -p $P -o $R/tmp/$T.cs.data -- sleep 4 > $T.cs-record.out 2>&1
v2=$(c voluntary_ctxt); n2=$(c nonvoluntary_ctxt)
echo "vol_per_s=$(( (v2 - v1) / 4 )) nonvol_per_s=$(( (n2 - n1) / 4 ))" > $T.cs.txt
perf script -i $R/tmp/$T.cs.data -F ip,sym,dso 2> /dev/null | awk '
  function flush() { if (n > 0) { cnt[kind " | " (eng == "" ? "-" : eng) " < " (eng2 == "" ? "-" : eng2)]++; total++ } n = 0; kind = "preempted/other"; eng = ""; eng2 = "" }
  BEGIN { kind = "preempted/other" }
  /^$/ { flush(); next }
  { n++; sym = $2
    if (sym ~ /pthread_cond_(timed)?wait/) kind = "cond wait"
    else if (kind != "cond wait" && sym ~ /(__lll_lock_wait|pthread_mutex_lock)/) kind = "mutex wait"
    else if (kind == "preempted/other" && sym ~ /futex_wait/) kind = "futex wait"
    else if (kind == "preempted/other" && sym ~ /(do_sys_poll|poll_schedule|sk_wait_data|unix_stream_read|tcp_recvmsg|sock_recvmsg|wait_woken)/) kind = "socket wait"
    else if (kind == "preempted/other" && sym ~ /(exit_to_usermode|prepare_exit_to_usermode|retint_user|smp_apic_timer|preempt_schedule)/) kind = "preempted"
    if ($0 ~ /libcubrid/) { if (eng == "") eng = sym; else if (eng2 == "") eng2 = sym } }
  END { flush(); printf "samples=%d\n", total; for (k in cnt) printf "%6.1f%% %s\n", 100 * cnt[k] / total, k }' | sort -rn | head -26 >> $T.cs.txt
perf sched record -o $R/tmp/$T.sched.data -- sleep 2 > $T.sched-record.out 2>&1
perf sched latency -i $R/tmp/$T.sched.data 2> /dev/null | grep -E 'cub_server|Task|TOTAL' | head -8 | cut -c1-150 >> $T.cs.txt
rm -f $R/tmp/$T.cs.data $R/tmp/$T.sched.data
