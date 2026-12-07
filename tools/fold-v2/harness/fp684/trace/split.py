#!/usr/bin/env python3
# usage: split.py <trace.log> <outdir> <class>=<vol.page.slot> ...
# workspace #684 trace validation: writes one log per named class from the TLATRACE lines of an instrumented run,
# with the lock modes folded to the model's (SCH_S -> IS; SIX, SCH_M, BU -> X) and the reader's events as p=rd.
# The model has at most 3 transactions, so a log ends where a fourth one arrives. Prints, per class, the events, the transactions and the classes that share its counter partition.
import re, sys
log, out = sys.argv[1], sys.argv[2]
want = dict(a.split('=') for a in sys.argv[3:])
MODE = {'SCHS': 'IS', 'SIX': 'X', 'SCHM': 'X', 'BU': 'X'}
def part(c):
    v, p, s = map(int, c.split('.'))
    h = (p * 2654435761) & 0xffffffff
    h ^= (s * 40503) & 0xffffffff
    h ^= v & 0xffffffff
    return h & 1023
lines = [l for l in open(log, errors='replace') if 'TLATRACE' in l]
classes = sorted({re.search(r' c=(\S+)', l).group(1) for l in lines})
for name, c in want.items():
    mine = [l for l in lines if ' c=%s ' % c in l]
    res = []
    for l in mine:
        l = re.sub(r' c=\S+', '', l.strip())
        l = re.sub(r'\b([mgb])=(\w+)', lambda m: '%s=%s' % (m.group(1), MODE.get(m.group(2), m.group(2))), l)
        if re.search(r' a=Rd(In|Read|Out)\b', l):
            l = re.sub(r' p=t\d+', ' p=rd', l)
        res.append(l)
    # the model has at most 3 transactions: the log is cut where a fourth one arrives (a prefix of the run)
    seen, kept = [], []
    for l in res:
        m = re.search(r' p=(t\d+)', l)
        if m and m.group(1) not in seen:
            if len(seen) == 3:
                break
            seen.append(m.group(1))
        kept.append(l)
    cut = len(res) - len(kept)
    res = kept
    open('%s/%s.log' % (out, name), 'w').write('\n'.join(res) + '\n')
    trans = sorted({re.search(r' p=(t\d+)', l).group(1) for l in res if re.search(r' p=t\d+', l)})
    if cut:
        print('%s: cut %d events from the arrival of a fourth transaction' % (name, cut))
    same = [x for x in classes if x != c and part(x) == part(c)]
    print('%s c=%s events=%d trans=%s same-partition=%s' % (name, c, len(res), ','.join(trans), same))
