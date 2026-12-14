#!/usr/bin/env python3
# leak_handle.py <port> <db> <server pid> <A|B> <n>: n connections, each opens two holdable SELECT handles and ends
# with COMMIT + ROLLBACK (A, the case whose rollback misses a handle) or ROLLBACK only (B, control), then closes.
# Prints the server's VmRSS after a warm-up of n/10 connections and after all n (OBS lines, no verdict).
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, args = sys.argv[:3], sys.argv[3:]
import probe_handle_bound as p  # noqa: E402  (runs the A/B/C probe once on import)

pid, case, n = int(args[0]), args[1], int(args[2])


def rss_kb():
    for line in open("/proc/%d/status" % pid):
        if line.startswith("VmRSS:"):
            return int(line.split()[1])


def one():
    c = p.CasConn(p.port, p.db, "dba", "")
    c.end_tran(True)
    for _ in range(2):
        h, _ = p.prepare(c, "select * from db_class", p.HOLDABLE)
        p.execute(c, h)
    if case == "A":
        c.end_tran(True)
    c.end_tran(False)
    c.close()


warm = n // 10
for _ in range(warm):
    one()
r0 = rss_kb()
for _ in range(n - warm):
    one()
r1 = rss_kb()
p.obs("leak %s" % case, "connections=%d rss_after_warmup_kb=%d rss_end_kb=%d growth_kb=%d per_conn_b=%.0f"
      % (n - warm, r0, r1, r1 - r0, (r1 - r0) * 1024.0 / (n - warm)))
