#!/usr/bin/env python3
# convert.py <raw log> [<raw log> ...] > <run>.log
# The instrumented build logs threads by OS thread id (p=<tid>), statements by hash (s=<16 hex>), builds by their
# field (b=<build>) and the refused set as hashes (blk=<h>,<h>); this numbers each by first appearance (threads and
# statements from 1, builds from 1) so that CrashBlockTrace reads model numbers, and prints the events in seq order.
import re, sys
events = []
for path in sys.argv[1:]:
    for line in open(path, errors="replace"):
        i = line.find("TLATRACE")
        if i >= 0:
            f = dict(t.partition("=")[::2] for t in line[i + 8:].split())
            events.append(f)
events.sort(key=lambda f: int(f["seq"]))
num = {"p": {}, "s": {}, "b": {}}
def n(kind, v):
    return num[kind].setdefault(v, len(num[kind]) + 1)
for f in events:
    if f.get("p", "0") != "0":
        f["p"] = str(n("p", f["p"]))
    for k in ("s", "b"):
        if k in f:
            f[k] = str(n(k, f[k]))
    if "blk" in f:
        mask = 0
        for h in filter(None, f["blk"].split(",")):
            mask |= 1 << (n("s", h) - 1)
        f["blk"] = str(mask)
    print("TLATRACE " + " ".join("%s=%s" % kv for kv in f.items()))
print("# threads %d statements %d builds %d" % (len(num["p"]), len(num["s"]), len(num["b"])), file=sys.stderr)
