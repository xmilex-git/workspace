#!/usr/bin/env python3
# measure_parse.py <prefix> <tag> <note>: one RESULT line and the per-thread-name lines of a measure.sh run.
import re, sys
from collections import defaultdict

pre, tag, note = sys.argv[1], sys.argv[2], sys.argv[3]
ops = 0
for line in open(pre + ".ycsb"):
    m = re.match(r"\[(READ|UPDATE|INSERT)\], Operations, ([0-9.]+)", line)
    if m:
        ops += int(float(m.group(2)))
    m = re.match(r"\[(READ|UPDATE|INSERT)\], Return=(\w+), ([0-9]+)", line)
    if m and m.group(2) not in ("OK", "0"):
        print("WARN %s %s" % (tag, line.strip()))
tot = {}
for line in open(pre + ".stat"):
    f = line.strip().split(",")
    if len(f) > 3 and f[0].isdigit():
        tot[f[2]] = int(f[0])
instr = defaultdict(int)
for line in open(pre + ".comm"):
    m = re.match(r"\s+[0-9.]+%\s+([0-9]+)\s+(\S.*?)\s*$", line)
    if m:
        instr[m.group(2)] += int(m.group(1)) * 200000
cs = defaultdict(int)
for line in open(pre + ".cscomm"):
    m = re.match(r"\s+[0-9.]+%\s+([0-9]+)\s+(\S.*?)\s*$", line)
    if m:
        cs[m.group(2)] += int(m.group(1))
calls = defaultdict(lambda: defaultdict(int))
comm = None
for line in open(pre + ".trace"):
    m = re.match(r"\s*(\S.*?) \((\d+)\), \d+ events", line)
    if m:
        comm = m.group(1)
        continue
    m = re.match(r"\s+([a-z_0-9]+)\s+(\d+)\s+(\d+)\s", line)
    if m and comm is not None:
        calls[comm][m.group(1)] += int(m.group(2))
d = max(ops, 1)
print("RESULT %s ops=%d instr_u/op=%.0f cs/op=%.2f syscalls/op=%.2f %s" % (
    tag, ops, tot.get("instructions:u", 0) / d, tot.get("context-switches", 0) / d,
    sum(sum(v.values()) for v in calls.values()) / d, note))
for c in sorted(set(instr) | set(calls) | set(cs), key=lambda c: -instr.get(c, 0)):
    sc = calls.get(c, {})
    top = " ".join("%s=%.2f" % (k, v / d) for k, v in sorted(sc.items(), key=lambda kv: -kv[1])[:8] if v / d >= 0.01)
    if instr.get(c, 0) / d < 50 and sum(sc.values()) / d < 0.01:
        continue
    print("THREAD %s %-24s instr_u/op=%8.0f cs/op=%5.2f syscalls/op=%6.2f  %s" % (tag, c, instr.get(c, 0) / d, cs.get(c, 0) / d,
                                                                         sum(sc.values()) / d, top))
