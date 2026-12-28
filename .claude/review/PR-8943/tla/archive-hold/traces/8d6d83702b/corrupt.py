#!/usr/bin/env python3
"""Corrupted copies of the normalized runs, for the reject cfgs (each must be refused by ArchiveHoldTrace).
usage: corrupt.py <traces dir>"""
import sys, re
d = sys.argv[1]
def load(name):
    return [l.rstrip("\n") for l in open("%s/%s.log" % (d, name))]
def save(name, lines):
    out = []
    for k, l in enumerate(lines, 1):
        out.append(re.sub(r"seq=\d+", "seq=%d" % k, l, count=1))
    open("%s/%s.log" % (d, name), "w").write("\n".join(out) + "\n")
def first(lines, pat, start=0):
    for k in range(start, len(lines)):
        if re.search(pat, lines[k]):
            return k
    sys.exit("no %r" % pat)

# 1. torn: the finder of P4 names the other index
t = load("torn")
k = first(t, r"a=P4 .* i=2 ")
t[k] = t[k].replace(" i=2 ", " i=1 ")
save("corrupt-torn-p4-other", t)

# 2. torn: the purger reads the new MVCCID before the master stores it (P3 moved ahead of the MW1 that wrote it)
t = load("torn")
p3 = first(t, r"a=P3 ")
m = re.search(r" m=(\d+)", t[p3]).group(1)
mw = max(j for j in range(p3) if re.search(r"a=MW1 .* m=%s\b" % m, t[j]))
line = t.pop(p3)
t.insert(mw, line)
save("corrupt-torn-p3-early", t)

# 3. wr: the second notification of a transaction claims the dedup state of another one
w = load("wr")
k = [j for j, l in enumerate(w) if " a=Note " in l][1]
w[k] = re.sub(r" rn=\d+", " rn=9", w[k])
save("corrupt-wr-dedup", w)

# 4. newc: the shutdown of the newcomer's index reports success (and -1435 follows)
n = load("newc")
k = first(n, r"a=R5 .* shut=0")
n[k] = n[k].replace("shut=0", "shut=1")
n.insert(k + 1, "TLATRACE seq=0 a=Ab p=pur i=1 t=%s" % re.search(r"a=R3 .* t=(\d+)", "\n".join(n)).group(1))
save("corrupt-newc-shut", n)
print("ok")
