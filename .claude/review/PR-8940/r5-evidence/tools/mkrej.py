# usage: python3 -I mkrej.py <run1.log> <run2.log> <outdir> : the five corrupted runs of the trace validation (PR 8940 review)
import sys, re
run1 = open(sys.argv[1]).read().splitlines()
run2 = open(sys.argv[2]).read().splitlines()
out = sys.argv[3]
def kv(line):
    return dict(re.findall(r'(\w+)=(-?\d+|\w+)', line))
def first(lines, pred):
    for i, l in enumerate(lines):
        if pred(l, kv(l)):
            return i
    raise SystemExit('no line for a reject')
def write(name, lines):
    open('%s/%s.log' % (out, name), 'w').write('\n'.join(lines) + '\n')
# rej-dh: the first split recovery read's dh + 1
L = list(run1); i = first(L, lambda l, k: k.get('a') == 'R' and k.get('p') == 'rcv' and k.get('sp') == '1')
L[i] = re.sub(r'dh=(\d+)', lambda m: 'dh=%d' % (int(m.group(1)) + 1), L[i]); write('rej-dh', L)
# rej-flag: the first CDC read's flag flipped
L = list(run1); i = first(L, lambda l, k: k.get('a') == 'R' and k.get('p') == 'cdc' and k.get('sp') == '1')
L[i] = L[i].replace(' sp=1 ', ' sp=0 '); write('rej-flag', L)
# rej-order: the first CDC read moved before its W, with a seq just below the W's
L = list(run1); i = first(L, lambda l, k: k.get('a') == 'R' and k.get('p') == 'cdc')
r = L.pop(i); idu = kv(r)['idu']
j = first(L, lambda l, k: k.get('a') == 'W' and k.get('idu') == idu)
wseq = int(kv(L[j])['seq'])
L.insert(j, re.sub(r'seq=\d+', 'seq=%d' % (wseq - 1), r)); write('rej-order', L)
# rej-split: the first split W logged as not split
L = list(run1); i = first(L, lambda l, k: k.get('a') == 'W' and k.get('sp') == '1')
L[i] = re.sub(r' sp=1 s=-?\d+ m=-?\d+ ', ' sp=0 s=-1 m=-1 ', L[i]); write('rej-split', L)
# rej-mid-dh: run2 with the first recovery read of a middle record's dh + 1
mids = set(kv(l)['idu'] for l in run2 if kv(l).get('a') == 'W' and int(kv(l).get('m', '-1')) > 0)
L = list(run2); i = first(L, lambda l, k: k.get('a') == 'R' and k.get('p') == 'rcv' and k.get('idu') in mids)
L[i] = re.sub(r'dh=(\d+)', lambda m: 'dh=%d' % (int(m.group(1)) + 1), L[i]); write('rej-mid-dh', L)
print('middle records %d, rcv reads of them %d, cdc reads of them %d' % (len(mids),
      sum(1 for l in run2 if kv(l).get('a') == 'R' and kv(l).get('p') == 'rcv' and kv(l).get('idu') in mids),
      sum(1 for l in run2 if kv(l).get('a') == 'R' and kv(l).get('p') == 'cdc' and kv(l).get('idu') in mids)))
