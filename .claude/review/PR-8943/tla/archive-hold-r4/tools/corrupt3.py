#!/usr/bin/env python3
"""Corrupted copies of the normalized runs of fd4e24aed7 (r3), for the reject cfgs (each must be refused by
ArchiveHoldTrace).
usage: corrupt3.py <traces dir>"""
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

# 3. work: the session lookup claims it found no session while the worker is still at the index
x = load("work")
k = first(x, r"a=R5 .* shut=0 found=1")
x[k] = x[k].replace(" found=1 ab=1", " found=0 ab=0")
save("corrupt-work-found0", x)

# 4. slot: the second checkpoint wake comes at a P0 where the aborted transaction is still at its index
s = load("slot")
k = first(s, r"a=P0 .* w2=1")
s[k] = s[k].replace(" w2=1", " w2=0")
j = max(i for i in range(k) if re.search(r"a=P0 .* w2=0", s[i]))
s[j] = s[j].replace(" w2=0", " w2=1")
save("corrupt-slot-early-wake", s)
print("ok")
