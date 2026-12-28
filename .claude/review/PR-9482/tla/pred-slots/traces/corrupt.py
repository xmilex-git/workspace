#!/usr/bin/env python3
# Python: rewrites one event of a recorded run by its fields. usage: corrupt.py (in the spec directory)
import re
def rd(f): return [l.rstrip() for l in open('traces/' + f) if 'TLATRACE' in l]
def wr(f, L, why):
    open('traces/' + f, 'w').write('# corrupted: ' + why + '\n' + '\n'.join(re.sub(r'seq=\d+', 'seq=%d' % (i + 1), l) for i, l in enumerate(L)) + '\n')
c = rd('conc.log')
r = next(k for k, l in enumerate(c) if 'a=Rem' in l and any('ok=1' in m for m in c[:k]))
o = next(k for k, l in enumerate(c) if k > r and 'a=Out' in l)
q = max(k for k in range(r) if 'a=Put' in c[k] and 'ok=1' in c[k])
wr('put-after-decache.log', c[:q] + c[q + 1:o + 1] + [c[q]] + c[o + 1:], 'the last put before a DDL moved behind the free of the entry')
x = next(k for k, l in enumerate(c) if 'a=Put1' in l and 'ok=0' in l)
wr('put-overwrites.log', [l.replace('ok=0', 'ok=1') if k == x else l for k, l in enumerate(c)], 'a put that found slot 1 full is logged as done')
u = rd('unlocked.log')
w = next(k for k, l in enumerate(u) if 'a=Own' in l and any('a=Put2' in m and 'ok=1' in m for m in u[:k]))
s = next(l for l in reversed(u[:w]) if 'a=Put1' in l and 'ok=1' in l).split('pred=')[1].split()[0]
wr('unlocked-takes.log', [l.replace('a=Own', 'a=Take1') + ' pred=' + s if k == w else l for k, l in enumerate(u)], 'a context without a lock takes the expression of slot 1')
g = rd('relock.log')
z = next(k for k, l in enumerate(g) if 'a=Gone' in l)
f = next(k for k, l in enumerate(g) if k > z and 'a=Free' in l)
wr('gone-puts-back.log', [l.replace('a=Gone', 'a=Held') if k == z else l.replace('a=Free', 'a=Put1') + ' ok=1' if k == f else l for k, l in enumerate(g)], 'a context whose transaction was aborted puts the expression back, as 412505acb did')
