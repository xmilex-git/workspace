#!/bin/bash
# expect: rc 2 for the first block, rc 0 for the second
h="$(dirname "$0")/no-uprobe.sh"
t() { printf '{"tool_input":{"command":%s}}' "$(jq -Rn --arg c "$2" '$c')" | bash "$h" >/dev/null 2>&1; rc=$?; [ "$rc" = "$1" ] && r=ok || r=FAIL; echo "$r rc=$rc :: $2"; }
P='perf pro''be'; B='bpftr''ace'; U='upro''be'
t 2 "sudo $P -x /x/lib.so -a f"
t 2 "sudo -n /usr/bin/$P --exec=/x/lib.so --add f"
t 2 "$B -e \"$U:/x:f {}\""
t 2 "sudo $B -e \"usdt:/x:p {}\""
t 2 "st""ap -e x"
t 2 "echo p:x /x:0x1 >> /sys/kernel/tracing/${U}_events"
t 0 "$P -l"
t 0 "perf stat -e instructions:u csql"
t 0 "grep -n $U AGENTS.md"
t 0 "perf record -g ls"
t 0 "$B -e \"kprobe:__x64_sys_fsync {}\""
