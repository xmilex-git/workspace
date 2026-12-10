#!/bin/bash
# PreToolUse(Bash) guard: refuse kernel uprobes. A uprobe hit in csql panicked the
# host kernel (6.9.4-1.el8.elrepo, shared by every container of 6.2) on 2026-12-10.
cmd=$(jq -r '.tool_input.command // empty')
pat='perf[[:space:]]+probe[^|;&]*[[:space:]](-x|--exec|-a|--add)([[:space:]=]|$)'
pat+='|bpftrace[^|;&]*(uprobe|uretprobe|usdt):'
pat+='|(^|[[:space:];|&(/])stap[[:space:]]'
pat+='|>>?[[:space:]]*[^[:space:]]*uprobe_events'
if printf '%s' "$cmd" | /usr/bin/grep -q -E "$pat"; then
  echo "Blocked: kernel uprobes (perf probe -x, bpftrace uprobe/usdt, SystemTap) are banned on this host: a uprobe hit panicked the shared kernel on 2026-12-10. Count calls with valgrind --tool=callgrind or a counter compiled into a scratch build; trace through an instrumented scratch build (AGENTS.md)." >&2
  exit 2
fi
exit 0
