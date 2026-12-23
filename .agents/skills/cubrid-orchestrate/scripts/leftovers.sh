#!/bin/bash
# usage: leftovers.sh <route> [<PR number>...] — list what work session <route> may have left on the host (P11): CTP run
# dirs whose tested install names one of the numbers, their core dirs, installs, worktrees and scratch named by one, and
# the TLA+ run dirs of the PRs' and issues' spec dirs
set -euo pipefail
route="${1:?usage: leftovers.sh <route> [<PR number>...]}"; shift
nums=("${route##*-}" "$@")
root=$(cd "$(dirname "$0")/../../../.." && pwd)
shopt -s nullglob nocaseglob
# a number names a path only as a whole number: 682 is not in a comment id like 4768267710
named() { [[ "$(basename "$1")" =~ (^|[^0-9])$2([^0-9]|$) ]]; }
for p in "$HOME/ctp-run-out/$(basename "$root")"/*/provenance.txt; do
  install=$(/usr/bin/grep -o -m1 'install=[^ ]*' "$p" || true)
  for n in "${nums[@]}"; do
    # any directory of the install path may carry the number (a CI tarball unpacks to scratch/pr<N>/runtime/<label>/CUBRID)
    hit=0; IFS=/ read -ra parts <<< "${install#install=}"
    for part in "${parts[@]}"; do [[ -n "$part" ]] && named "$part" "$n" && { hit=1; break; }; done
    (( hit )) || continue
    run=$(basename "$(dirname "$p")")
    echo "$(dirname "$p")"
    [[ -e "/bench/hdd/core/ctp/$run" ]] && echo "/bench/hdd/core/ctp/$run"
    break
  done
done
for n in "${nums[@]}"; do
  # tsan installs, nix GC roots (.git_ignored_dir/<route>-nix) and port-claim confs are named by the route too (ws-658)
  for d in "$HOME"/optdebug/*"$n"* "$HOME"/release/*"$n"* "$HOME"/tsan/*"$n"* "$HOME"/dev/cubrid-worktree/*"$n"* \
    "$HOME"/dev/cubrid-tc-worktree/*"$n"* "$HOME"/dev/cubrid-tc-ex-worktree/*"$n"* "$root"/.git_ignored_dir/*"$n"* "$root"/.git_ignored_dir/conf/*"$n"*.conf \
    "$root"/.git_ignored_dir/scratch/*"$n"* "$root"/.git_ignored_dir/scratch/tc-author/*"$n"*; do
    named "$d" "$n" && echo "$d"
  done
  # tla-check names a run dir after its spec dir: <spec dir basename>-<stamp>-<pid>
  for spec in "$root"/.claude/review/PR-"$n"/tla/*/ "$root"/docs/tla/*"$n"*/; do
    [[ "$spec" == "$root"/docs/tla/* ]] && ! named "$spec" "$n" && continue
    for d in "$root/.git_ignored_dir/scratch/tla/$(basename "$spec")"-*; do echo "$d"; done
  done
done | sort -u
