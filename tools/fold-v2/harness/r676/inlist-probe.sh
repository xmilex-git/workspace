#!/bin/bash
# inlist-probe.sh <install> <tag> [values]: one JDBC statement "select count(*) from t676 where id in (0,1,...,N-1)"
# (N = values, default 200000) through the mem-probe broker (no memory limit). Prints the client's result, whether
# the server still runs afterwards, the stack limit of cub_server and of each cub_cas (develop), and the newest core
# of this install's processes. Port claim ws676s1.
set -u
INST=${1:?install}; TAG=${2:?tag}; N=${3:-200000}
WS=/home/cubrid/dev/workspace
OUT=$WS/.git_ignored_dir/scratch/ws676/mem-$TAG-hard
( sleep 6; for p in $(pgrep -u "$USER" -f "cub_server mem676\$") $(pgrep -u "$USER" -x cub_cas); do
    [ "$(readlink /proc/$p/exe 2>/dev/null | cut -c1-${#INST})" = "$INST" ] || continue
    echo "LIMIT $(cat /proc/$p/comm) pid $p $(grep 'Max stack size' /proc/$p/limits)"; done > "$WS/.git_ignored_dir/scratch/ws676/inlist-$TAG.limits" ) &
IN_LIST=$N bash $WS/tools/fold-v2/harness/r676/mem-probe.sh "$INST" "$TAG" hard 1G 2>&1 | grep -E '^TAG|^STEP' | cut -c1-200
wait
cat "$WS/.git_ignored_dir/scratch/ws676/inlist-$TAG.limits"
echo "server log tail: $(grep -h -m3 -i 'crash\|signal\|SIGSEGV' "$INST"/log/server/mem676_*.err 2>/dev/null | tail -1)"
for c in $(ls -t /data/core/ 2>/dev/null | head -5); do f=/data/core/$c; file "$f" | grep -q "execfn: '$INST" && echo "CORE $f $(file "$f" | grep -o "from '[^']*'")"; done
