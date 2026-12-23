#!/bin/bash
# usage: tools/skills/check-pitfalls-drift.sh .agents/skills/<name>
# A rule lives in SKILL.md (or another .md of the skill) with (P<n>); its incident lives in PITFALLS.md as "### P<n> — title" (ADR 0033).
# Fails on a (P<n>) without an incident, on a double number, and, while a skill still has the old "- Rule:" lines, on one that differs from its rule.
# Prints, without failing, each incident that no rule names: it can go.
d="${1:?usage: check-pitfalls-drift.sh .agents/skills/<name>}"; rc=0; p="$d/PITFALLS.md"
mapfile -t others < <(ls "$d"/*.md "$d"/*/*.md 2>/dev/null | /usr/bin/grep -v '/PITFALLS.md$')
while IFS= read -r line; do
  s="${line#- Rule: }"; /usr/bin/grep -qF -- "$s" "${others[@]}" || { echo "MISSING rule text: ${s:0:80}"; rc=1; }
done < <(/usr/bin/grep '^- Rule: ' "$p")
refs=$(cat "${others[@]}" | /usr/bin/grep -oE '\(P[0-9]+(, P[0-9]+)*\)' | /usr/bin/grep -oE 'P[0-9]+' | sort -u)
for n in $refs; do /usr/bin/grep -qE "^### $n —" "$p" || { echo "NO ENTRY for $n"; rc=1; }; done
dups=$(/usr/bin/grep -oE '^### P[0-9]+' "$p" | sort | uniq -d); [ -z "$dups" ] || { echo "DUPLICATE headings: $dups"; rc=1; }
unused=$(comm -23 <(/usr/bin/grep -oE '^### P[0-9]+' "$p" | cut -c5- | sort -u) <(cat "${others[@]}" | /usr/bin/grep -oE '\bP[0-9]+\b' | sort -u) | paste -sd' ')
[ -z "$unused" ] || echo "note: no rule names $unused"
echo "incidents: $(/usr/bin/grep -cE '^### P[0-9]+' "$p"), refs: $(wc -w <<< "$refs"), SKILL.md bytes: $(wc -c < "$d/SKILL.md")"
exit $rc
