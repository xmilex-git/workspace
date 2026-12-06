#!/bin/bash
# hook-sys.sh <run>: HOOK_DELAY s into the run, count address-space syscalls, page faults and switches of this effort's cub_server for 5 s.
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/p99; R=$1
pid=""; for p in $(pgrep -u cubrid cub_server); do case "$(readlink /proc/$p/exe)" in *p99*) pid=$p;; esac; done
[ -n "$pid" ] || { echo "no server"; exit 1; }
sleep ${HOOK_DELAY:-15}
echo "pid=$pid nlwp=$(ps -o nlwp= -p $pid) rss_kb=$(/usr/bin/grep VmRSS /proc/$pid/status | awk '{print $2}') load=$(cat /proc/loadavg)"
sudo /home/cubrid/.nix-profile/bin/perf stat -p $pid -e syscalls:sys_enter_mmap,syscalls:sys_enter_munmap,syscalls:sys_enter_brk,syscalls:sys_enter_mprotect,syscalls:sys_enter_madvise,syscalls:sys_enter_futex,syscalls:sys_enter_sched_yield,syscalls:sys_enter_nanosleep,syscalls:sys_enter_poll,syscalls:sys_enter_recvfrom,syscalls:sys_enter_read,syscalls:sys_enter_sendto,syscalls:sys_enter_write,syscalls:sys_enter_writev,syscalls:sys_enter_sendmsg,raw_syscalls:sys_enter,page-faults,context-switches,cpu-migrations,task-clock -- sleep 5 2>&1
