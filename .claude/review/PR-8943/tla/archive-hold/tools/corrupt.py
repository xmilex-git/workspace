#!/usr/bin/env python3
"""Corrupted copies of the normalized runs of f2e1437476, for the reject cfgs (each must be refused by ArchiveHoldTrace).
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

# 1. wr: the finder of P4 names the other index than the one it found
w = load("wr")
k = first(w, r"a=P4 .* i=[12] ")
w[k] = re.sub(r" i=([12]) ", lambda m: " i=%d " % (3 - int(m.group(1))), w[k])
save("corrupt-wr-p4-other", w)

# 2. rd: the purger's P13 returns an MVCCID the master has not stored yet (P13 moved ahead of the MW12 that wrote it)
r = load("rd")
p13 = first(r, r"a=P13 .* r=[1-9]")
m = re.search(r" m=(\d+)", r[p13]).group(1)
mw = max(j for j in range(p13) if re.search(r"a=MW12 .* m=%s\b" % m, r[j]))
line = r.pop(p13)
r.insert(mw, line)
save("corrupt-rd-p13-early", r)

# 3. wr: the second notification of a transaction claims the dedup state of another one
w = load("wr")
k = [j for j, l in enumerate(w) if " a=Note " in l][1]
w[k] = re.sub(r" rn=\d+", " rn=9", w[k])
save("corrupt-wr-dedup", w)

# 4. newc: the interrupt lands on the client that took the index after the old one left (client 229, U_NEW)
n = load("newc")
k = first(n, r"a=R4 ")
old_c = re.search(r" c=(\d+)", n[k]).group(1)
new_c = [m.group(1) for m in re.finditer(r"a=Tx p=1 c=(\d+) ", "\n".join(n[k + 1:])) if m.group(1) not in (old_c, "0")][0]
assert new_c != old_c, (new_c, old_c)
n[k] = re.sub(r" c=\d+", " c=%s" % new_c, n[k])
save("corrupt-newc-r4-newcomer", n)

# 5. work: the lookup finds the client's connection at the worker's own index (no -1435 may follow)
x = load("work")
k = first(x, r"a=R5w ")
i = re.search(r" i=(\d+)", x[k]).group(1)
x[k] = re.sub(r" ct=\d+", " ct=%s" % i, x[k])
save("corrupt-work-ct-self", x)
print("ok")
