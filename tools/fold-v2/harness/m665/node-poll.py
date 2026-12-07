#!/usr/bin/env python3
# node-poll.py <secs> [period_ms]: runs ON a perf server beside a measured YCSB run (via node-poll.sh, HOOK of m662/ycsb-node.sh).
# Polls /proc/<pid>/task/<tid>/schedstat of cub_server, cub_cas and the YCSB JVM. A thread whose run_ns and run-delay are
# both unchanged across polls is "frozen" (asleep or runnable-but-queued: the kernel adds run-delay only when the thread
# gets a CPU). When a frozen streak ends, the run-delay it brings is the part of the streak spent in the run queue.
# Output: per thread-name group, a histogram of frozen streaks by length with the queued share of each bucket.
import os, sys, time, subprocess, collections
secs = float(sys.argv[1]); period = (float(sys.argv[2]) if len(sys.argv) > 2 else 10) / 1000
pids = subprocess.run(['pgrep', '-u', str(os.getuid()), 'cub_server|java|cub_cas'], stdout=subprocess.PIPE).stdout.split()
th = []  # [fd, group, run, wait, slices, frozen_since]
for p in pids:
    p = p.decode()
    for t in os.listdir('/proc/%s/task' % p):
        try:
            g = open('/proc/%s/task/%s/comm' % (p, t)).read().strip()
            fd = os.open('/proc/%s/task/%s/schedstat' % (p, t), os.O_RDONLY)
        except OSError:
            continue
        if g.startswith('Thread-'): g = 'jvm-Thread'
        r, w, s = map(int, os.pread(fd, 100, 0).split())
        th.append([fd, g, r, w, s, None])
B = [0, 5, 10, 20, 40, 80, 160, 1e9]  # ms
H = collections.defaultdict(lambda: [[0, 0.0, 0.0] for _ in B])  # group -> bucket -> [streaks, frozen_ms, queued_ms]
T = collections.defaultdict(lambda: [0, 0.0, 0.0, 0])           # group -> threads, run_ms, wait_ms, slices
for x in th: T[x[1]][0] += 1
t0 = time.monotonic(); polls = 0; late = 0; last = t0
while True:
    now = time.monotonic()
    if now - t0 >= secs: break
    if now - last > 3 * period: late += 1
    last = now; polls += 1
    for x in th:
        try: r, w, s = map(int, os.pread(x[0], 100, 0).split())
        except (OSError, ValueError): continue
        if r == x[2] and w == x[3]:
            if x[5] is None: x[5] = now - period
            continue
        tt = T[x[1]]; tt[1] += (r - x[2]) / 1e6; tt[2] += (w - x[3]) / 1e6; tt[3] += s - x[4]
        if x[5] is not None:
            fz = (now - x[5]) * 1000; q = min((w - x[3]) / 1e6, fz)
            for i in range(len(B) - 1, -1, -1):
                if fz >= B[i]:
                    h = H[x[1]][i]; h[0] += 1; h[1] += fz; h[2] += q; break
            x[5] = None
        x[2], x[3], x[4] = r, w, s
    d = period - (time.monotonic() - now)
    if d > 0: time.sleep(d)
el = time.monotonic() - t0
print('POLL secs=%.1f polls=%d late_polls=%d threads=%d period_ms=%.0f' % (el, polls, late, len(th), period * 1000))
for g, tt in sorted(T.items(), key=lambda kv: -kv[1][1]):
    if tt[1] < 50: continue
    print('G %-14s threads=%d run_ms=%.0f wait_ms=%.0f slices=%d wait_per_slice_us=%.0f' % (g, tt[0], tt[1], tt[2], tt[3], tt[2] * 1000 / max(tt[3], 1)))
    for i, h in enumerate(H[g]):
        if h[0]: print('  frozen>=%-4dms streaks=%-7d per_s=%-8.1f frozen_ms=%-9.0f queued_ms=%-9.0f queued_share=%.2f' % (B[i], h[0], h[0] / el, h[1], h[2], h[2] / h[1]))
