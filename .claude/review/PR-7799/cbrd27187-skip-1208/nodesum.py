#!/usr/bin/env python3
# nodesum.py <exec.log>...: the perf node's R lines as markdown tables, per parallelism: develop vs PR, cold and warm
# walls of both repetitions, the group-by mode, the parallel workers, the warm max ioread and the result digest
import re
import sys
from collections import defaultdict

ROW = re.compile(r'^R (.*)$')
KV = re.compile(r'(\w+)=(\[[^\]]*\]|\S*)')
rows = []
for path in sys.argv[1:]:
    for line in open(path, errors='replace'):
        m = ROW.match(line.strip())
        if m:
            rows.append({k: v.strip('[]') for k, v in KV.findall(m.group(1))})

probe = [r for r in rows if r['tag'] in ('probe', 'smoke')]
if probe:
    print('## probes (parallelism 4)\n')
    print('| q | build | run | wall s | groupby hash/sort | px workers | result |')
    print('|---|---|---|---|---|---|---|')
    for r in probe:
        print(f"| {r['q']} | {r['b']} | {r['run']} | {r['wall']} | {r['gby']} | {r['px']} | {r['first']} ({r['res']}) |")
    print()

t = defaultdict(list)
for r in rows:
    m = re.match(r't(\d)-p(\d+)', r['tag'])
    if m:
        t[(m.group(2), r['q'], r['b'], r['run'])].append((m.group(1), r))
qs = []
for r in rows:
    if r['tag'].startswith('t') and r['q'] not in qs:
        qs.append(r['q'])

def med(v):
    v = sorted(v)
    return v[len(v) // 2] if len(v) % 2 else (v[len(v) // 2 - 1] + v[len(v) // 2]) / 2

for p in ('4', '1'):
    if not any(k[0] == p for k in t):
        continue
    print(f'## parallelism={p}\n')
    print('| q | build | cold s (rep1, rep2) | warm s (rep1, rep2) | warm median | groupby | px | warm ioread | sdaW MB max | result |')
    print('|---|---|---|---|---|---|---|---|---|---|')
    for q in qs:
        digests = set()
        for b in ('dev', 'pr'):
            c = t.get((p, q, b, 'cold'), [])
            w = t.get((p, q, b, 'warm'), [])
            if not w:
                continue
            cw = ', '.join(x['wall'] for _, x in sorted(c, key=lambda e: e[0]))
            ww = ', '.join(x['wall'] for _, x in sorted(w, key=lambda e: e[0]))
            wm = med([float(x['wall']) for _, x in w])
            last = w[-1][1]
            io = ','.join(x['io'] for _, x in w)
            sdaw = max(int(x['sdaW'].rstrip('MB') or 0) for _, x in c + w)
            for _, x in c + w:
                digests.add(x['res'])
            print(f"| {q} | {b} | {cw} | {ww} | {wm:.3f} | {last['gby']} | {last['px']} | {io} | {sdaw} | {last['first']} |")
        print(f"| {q} | results equal | {'YES' if len(digests) == 1 else 'NO ' + str(sorted(digests))} | | | | | | | |")
    print()
