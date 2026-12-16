#!/usr/bin/env python3
# convert.py <raw log> [<k>] > <run>.log
# The instrumented build logs every thread by its OS thread id (p=<tid>) and sizes in bytes. ReadAheadTrace follows
# one session thread: this keeps the thread whose Top comes k-th among the threads (first by default) and the channel thread's Yield events, orders the
# events by seq, turns the sizes into units of 4 bytes (the requests of a recorded run are sized in units) and names
# the session thread p=1, the channel thread p=0 (the trace spec reads neither).
import sys
events = []
for line in open(sys.argv[1], errors="replace"):
    i = line.find("TLATRACE")
    if i >= 0:
        events.append(dict(t.partition("=")[::2] for t in line[i + 8:].split()))
events.sort(key=lambda f: int(f["seq"]))
tops = []
for f in events:
    if f["a"] == "Top" and f["p"] not in tops:
        tops.append(f["p"])
session = tops[int(sys.argv[2]) - 1 if len(sys.argv) > 2 else 0]
kept = 0
for f in events:
    if f["p"] != session and f["a"] != "Yield":
        continue
    for k in ("n", "k"):
        if k in f:
            assert int(f[k]) % 4 == 0, f
            f[k] = str(int(f[k]) // 4)
    f["p"] = "0" if f["a"] == "Yield" else "1"
    print("TLATRACE " + " ".join("%s=%s" % kv for kv in f.items()))
    kept += 1
print("# %d events of thread %s (of %d)" % (kept, session, len(events)), file=sys.stderr)
