#!/usr/bin/env python3
"""Turn raw TLATRACE lines (p=<thread index>, c=<clone pointer>) into model names.
usage: convert.py <raw.log> > <run>.log
Workers w1.. and clones c1.. by first appearance (p=leader stays); a WProbeErr that the dptr logs right
after the same thread's WBuildErr is the same failure seen by the enclosing block: dropped."""
import re, sys
lines = []
for l in open(sys.argv[1]):
    m = re.search(r'TLATRACE seq=(\d+) (.*)$', l.strip())
    if m:
        f = dict(kv.split('=', 1) for kv in m.group(2).split())
        lines.append((int(m.group(1)), f))
lines.sort(key=lambda x: x[0])
wmap, cmap, out, last = {}, {}, [], {}
for seq, f in lines:
    p = f['p']
    if p == 'leader':
        out.append('TLATRACE seq=%d ' % seq + ' '.join('%s=%s' % kv for kv in f.items()))
        continue
    if p not in wmap:
        wmap[p] = 'w%d' % (len(wmap) + 1)
    if f['a'] == 'WProbeErr' and last.get(p) == 'WBuildErr':
        last[p] = 'WProbeErr-folded'
        continue
    last[p] = f['a']
    f['p'] = wmap[p]
    if 'c' in f:
        if f['c'] not in cmap:
            cmap[f['c']] = 'c%d' % (len(cmap) + 1)
        f['c'] = cmap[f['c']]
    out.append('TLATRACE seq=%d ' % seq + ' '.join('%s=%s' % kv for kv in f.items()))
print('\n'.join(out))
sys.stderr.write('workers %s clones %s events %d\n' % (sorted(wmap.values()), sorted(cmap.values()), len(out)))
