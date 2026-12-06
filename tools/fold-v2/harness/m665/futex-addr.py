#!/usr/bin/env python3
# futex-addr.py <perf script output>: futex waits by address; a wait = enter .. the tid's next exit. Shows one stack seen per address.
import sys, re, collections
hdr = re.compile(r'^(\S.*?)\s+(\d+)\s+\[\d+\]\s+([\d.]+):\s+syscalls:(sys_enter_futex|sys_exit_futex):\s*(.*)')
ent = {}; agg = collections.defaultdict(lambda: [0, 0.0, 0.0, 0]); stacks = collections.defaultdict(collections.Counter)
cur = None; frames = []; eagain = collections.Counter()
def flush():
    global cur, frames
    if cur and cur[1] and frames:
        fr = [f for f in frames if not re.search(r'pthread|__lll|futex|syscall|\[unknown\]', f)]
        stacks[cur[1]][' < '.join(fr[:5])] += 1
    cur = None; frames = []
for line in open(sys.argv[1], errors='replace'):
    m = hdr.match(line)
    if m:
        flush()
        tid, t, ev, rest = m.group(2), float(m.group(3)), m.group(4), m.group(5)
        if ev == 'sys_enter_futex':
            ua = re.search(r'uaddr=(0x[0-9a-f]+)', rest).group(1); ent[tid] = (t, ua); cur = (tid, ua)
        elif tid in ent:
            t0, ua = ent.pop(tid); a = agg[ua]; d = t - t0; a[0] += 1; a[1] += d; a[2] = max(a[2], d)
            if rest.strip() == '0xfffffffffffffff5': a[3] += 1
        continue
    s = line.strip()
    if s and cur:
        p = s.split(None, 1)
        if len(p) == 2: frames.append(re.sub(r'\+0x[0-9a-f]+', '', p[1]).split(' (')[0])
flush()
print("addresses %d, waits %d, total %.3f s" % (len(agg), sum(a[0] for a in agg.values()), sum(a[1] for a in agg.values())))
for ua, a in sorted(agg.items(), key=lambda x: -x[1][0])[:14]:
    st = stacks[ua].most_common(2)
    print("%s waits %6d eagain %6d total %8.3f s avg %7.1f us max %7.1f ms | %s" % (ua, a[0], a[3], a[1], a[1]/a[0]*1e6, a[2]*1e3, ' || '.join("%dx %s" % (c, s) for s, c in st)))
