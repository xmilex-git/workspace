#!/usr/bin/env python3
# summarize.py <results-local.txt>: per side and job, the request-path threads' instructions:u, context switches and
# system calls per operation (develop: cub_cas, transaction, connections, coordinator; fold: session, adoption-chan
# — the session thread's name before its rename —, connections, coordinator), each round, and the poll/read share.
import re, sys
from collections import defaultdict
PATH = {"cub_cas", "transaction", "connections", "coordinator", "session", "adoption-chan"}
rows = defaultdict(lambda: defaultdict(lambda: defaultdict(float)))
tot = {}
for line in open(sys.argv[1]):
    m = re.match(r"RESULT (\S+) ops=\d+ instr_u/op=(\d+)", line)
    if m:
        tot[m.group(1)] = int(m.group(2))
    m = re.match(r"THREAD (\S+) (\S+)\s+instr_u/op=\s*(\d+) cs/op=\s*([0-9.]+) syscalls/op=\s*([0-9.]+)\s*(.*)", line)
    if m and m.group(2) in PATH:
        r = rows[m.group(1)][m.group(2)]
        r["instr"] += int(m.group(3)); r["cs"] += float(m.group(4)); r["sys"] += float(m.group(5))
        for kv in m.group(6).split():
            k, v = kv.split("=")
            r["sc:" + k] += float(v)
out = defaultdict(list)
for tag, threads in rows.items():
    m = re.match(r"(dev|fold-[0-9a-f]+)-(\S+)-(\d+)$", tag)
    side, job, n = m.group(1), m.group(2), m.group(3)
    s = defaultdict(float)
    for r in threads.values():
        for k, v in r.items():
            s[k] += v
    out[(job, side)].append((n, tot.get(tag, 0), s))
print("| job | side | round | total instr_u/op | path instr_u/op | path cs/op | path syscalls/op | poll | read+recvfrom | write+send* | rt_sigaction | epoll* | futex |")
print("|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
for (job, side) in sorted(out, key=lambda k: (k[0], k[1])):
    for n, t, s in sorted(out[(job, side)]):
        g = lambda *ks: sum(s.get("sc:" + k, 0) for k in ks)
        print("| %s | %s | %s | %d | %d | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f |" % (
            job, side, n, t, s["instr"], s["cs"], s["sys"], g("poll"), g("read", "recvfrom"),
            g("write", "writev", "sendmsg", "sendto"), g("rt_sigaction"), g("epoll_wait", "epoll_ctl"), g("futex")))
