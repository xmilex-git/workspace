#!/usr/bin/env python3
# build the r2 trace set: run1 + corrupted copies + code-mutant traces (PR 8940 r2 review)
import re, sys, shutil, os
O = sys.argv[1]; D = sys.argv[2]   # O = r2/out, D = spec traces dir
os.makedirs(D, exist_ok=True)
for f in os.listdir(D):
    os.remove(os.path.join(D, f))
src = open(os.path.join(O, 'trace-trun1.log')).read().splitlines()
lines = [l for l in src if 'TLATRACE' in l]
def kv(l): return dict(re.findall(r'(\w+)=(\S+)', l[l.index('TLATRACE'):]))
open(os.path.join(D, 'run1.log'), 'w').write('\n'.join(lines) + '\n')
# rej-dh: the first recovery read of an aligned record decodes another redo
out = list(lines)
for i, l in enumerate(out):
    d = kv(l)
    if d.get('a') == 'R' and d.get('p') == 'rcv' and d.get('al') == '1':
        out[i] = re.sub(r'dh=(\d+)', lambda m: 'dh=%d' % (int(m.group(1)) + 1), l); break
else: sys.exit('no aligned rcv read')
open(os.path.join(D, 'rej-dh.log'), 'w').write('\n'.join(out) + '\n')
# rej-al: the first CDC read reports the other flag
out = list(lines)
for i, l in enumerate(out):
    d = kv(l)
    if d.get('a') == 'R' and d.get('p') == 'cdc':
        out[i] = re.sub(r' al=(\d)', lambda m: ' al=%d' % (1 - int(m.group(1))), l); break
else: sys.exit('no cdc read')
open(os.path.join(D, 'rej-al.log'), 'w').write('\n'.join(out) + '\n')
# rej-order: the first CDC read is moved before the W of its record (seq just below it)
out = list(lines)
for i, l in enumerate(out):
    d = kv(l)
    if d.get('a') == 'R' and d.get('p') == 'cdc':
        idu = d['idu']; break
w = next(j for j, l in enumerate(out) if kv(l).get('a') == 'W' and kv(l).get('idu') == idu)
r = out.pop(i)
wseq = int(kv(out[w])['seq'])
out.insert(w, re.sub(r'seq=\d+', 'seq=%d' % (wseq - 1), r))
open(os.path.join(D, 'rej-order.log'), 'w').write('\n'.join(out) + '\n')
# rej-sel: the first aligned W logs counts that tie (the head keeps log_diff on a tie)
out = list(lines)
for i, l in enumerate(out):
    d = kv(l)
    if d.get('a') == 'W' and d.get('al') == '1' and int(d.get('lb', '-1')) >= 0:
        out[i] = re.sub(r' lb=-?\d+', ' lb=' + d['lf'], l); break
else: sys.exit('no aligned W with counts')
open(os.path.join(D, 'rej-sel.log'), 'w').write('\n'.join(out) + '\n')
for m in ['tbasewriter', 'trcvignores', 'tcdcignores', 'tnohdrlench', 'talwaysbody', 'ttiebody']:
    p = os.path.join(O, 'trace-%s.log' % m)
    if os.path.exists(p):
        ls = [l for l in open(p).read().splitlines() if 'TLATRACE' in l]
        open(os.path.join(D, 'mut-%s.log' % m), 'w').write('\n'.join(ls) + '\n')
print('ok', len(lines), 'events')
