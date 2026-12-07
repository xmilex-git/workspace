#!/bin/bash
# usage: leftovers.sh <route> [<PR number>...] — list what work session <route> may have left on the host (P11): CTP run
# dirs whose tested install names one of the numbers, their core dirs, and installs, worktrees and scratch named by one
set -euo pipefail
route="${1:?usage: leftovers.sh <route> [<PR number>...]}"; shift
nums=("${route##*-}" "$@")
root=$(cd "$(dirname "$0")/../../../.." && pwd)
shopt -s nullglob nocaseglob
for p in "$HOME/ctp-run-out/$(basename "$root")"/*/provenance.txt; do
  install=$(/usr/bin/grep -o -m1 'install=[^ ]*' "$p" || true)
  for n in "${nums[@]}"; do
    [[ "$install" == *"$n"* ]] || continue
    run=$(basename "$(dirname "$p")")
    echo "$(dirname "$p")"
    [[ -e "/bench/hdd/core/ctp/$run" ]] && echo "/bench/hdd/core/ctp/$run"
    break
  done
done
for n in "${nums[@]}"; do
  for d in "$HOME"/optdebug/*"$n"* "$HOME"/release/*"$n"* "$HOME"/dev/cubrid-worktree/*"$n"* "$HOME"/dev/tc-worktree/*"$n"* \
    "$root"/.git_ignored_dir/scratch/*"$n"*; do
    echo "$d"
  done
done | sort -u
