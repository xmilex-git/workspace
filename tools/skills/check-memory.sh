#!/usr/bin/env bash
# check-memory.sh: warns when auto-memory grows into a log again: an index or pending list too long, a note no index
# names, a link to a note that is gone, a note of a PR or a workspace issue that is closed. Prints only; exit 0.
M=${1:-$HOME/.claude/projects/-home-cubrid-dev-workspace/memory}; [ -d "$M" ] || exit 0; cd "$M" || exit 0
for l in MEMORY.md:40:6000 orchestrate-pending.md:60:12000; do IFS=: read -r f n b <<< "$l"; [ -e "$f" ] || continue
  [ "$(wc -l < "$f")" -le "$n" ] && [ "$(wc -c < "$f")" -le "$b" ] || echo "[WARN] $f: $(wc -l < "$f") lines, $(wc -c < "$f") bytes (at most $n and $b): keep only what is still owed"; done
for f in *.md; do
  [ "$f" = MEMORY.md ] || /usr/bin/grep -qF "($f)" MEMORY.md || echo "[WARN] $f is not in MEMORY.md"
  [ "$(wc -c < "$f")" -le 20000 ] || echo "[WARN] $f: $(wc -c < "$f") bytes: cut what a later decision replaced"
  for k in $(/usr/bin/grep -oE '\[\[[a-z0-9-]+\]\]' "$f" | tr -d '[]' | sort -u); do [ -e "$k.md" ] || echo "[WARN] $f links to $k, which is gone"; done
  s=; if [[ $f =~ ^pr([0-9]+)- ]]; then s=$(timeout 10 gh pr view "${BASH_REMATCH[1]}" -R CUBRID/cubrid --json state --jq .state 2> /dev/null)
  elif [[ $f =~ ^issue([0-9]+)- ]]; then s=$(timeout 10 gh issue view "${BASH_REMATCH[1]}" -R xmilex-git/workspace --json state --jq .state 2> /dev/null); fi
  [[ "$s" =~ ^(MERGED|CLOSED)$ ]] && echo "[WARN] $f: its tracker is $s"
done
exit 0
