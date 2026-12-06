#!/bin/bash
# hook-futex.sh <run>: HOOK_DELAY s into the measured run, record HOOK_SECS s of futex waits of this effort's cub_server with DWARF stacks.
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/p99; R=$1
pid=""; for p in $(pgrep -u cubrid cub_server); do case "$(readlink /proc/$p/exe)" in *p99*) pid=$p;; esac; done
[ -n "$pid" ] || { echo "no server"; exit 1; }
sleep ${HOOK_DELAY:-40}
echo "pid=$pid nlwp=$(ps -o nlwp= -p $pid) load=$(cat /proc/loadavg)"
sudo /home/cubrid/.nix-profile/bin/perf record -p $pid -e syscalls:sys_enter_futex --filter 'op==0||op==128||op==9||op==137||op==393' -e syscalls:sys_exit_futex --call-graph dwarf,4096 -o $S/out/$R.perf.data -- sleep ${HOOK_SECS:-3} > $S/out/$R.perf.err 2>&1
sudo /usr/bin/chown cubrid $S/out/$R.perf.data
ls -la $S/out/$R.perf.data
