#!/usr/bin/env python3
# diff_tasks.py <expected> <actual> [task-number ...] - workspace #718: compares two cmdep_run outputs task by task
# (a task starts at its "@<symbol> rc=..." line) and prints, per task, the count of differing lines and, for the
# tasks named (all when none is named), the unified diff of that task.
import difflib
import sys


def tasks(path):
    out, cur = [], None
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\n")
        if line.startswith("@"):
            cur = [line]
            out.append(cur)
        elif cur is not None:
            cur.append(line)
    return out


exp, act = tasks(sys.argv[1]), tasks(sys.argv[2])
show = {int(a) for a in sys.argv[3:]}
total = 0
for i in range(max(len(exp), len(act))):
    e = exp[i] if i < len(exp) else []
    a = act[i] if i < len(act) else []
    d = [l for l in difflib.unified_diff(e, a, lineterm="", n=0) if l[:1] in "+-" and l[:3] not in ("+++", "---")]
    total += len(d)
    head = (e or a or ["?"])[0]
    print(f"{i + 1:3d} {len(d):5d}  {head}")
    if d and (not show or i + 1 in show):
        for l in difflib.unified_diff(e, a, lineterm="", n=0):
            if l[:3] not in ("+++", "---"):
                print("      " + l)
print(f"total differing lines: {total}")
