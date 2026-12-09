#!/usr/bin/env python3
# names.py <raw log> > <log>: thread entry indexes of p= and w= become s1, s2, s3 in order of appearance (the
# pool's own actors keep p=-1 as p=d); a run with more than three entries is refused.
import re, sys
names = {}
def nm(m):
    k, v = m.group(1), m.group(2)
    if v == '-1':
        return k + '=d'
    if v not in names:
        names[v] = 's%d' % (len(names) + 1)
    return k + '=' + names[v]
out = []
for line in open(sys.argv[1]):
    if 'TLATRACE' in line:
        out.append(re.sub(r'\b(p|w)=(-?\d+)', nm, line))
if len(names) > 3:
    sys.exit('more than three thread entries: %s' % names)
sys.stdout.write(''.join(out))
