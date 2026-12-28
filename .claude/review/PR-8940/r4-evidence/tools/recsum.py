# usage: python3 -I recsum.py <trace>... : per (ul, rl, uf, rf, sp, m>0) group of update W events: count, mean s, mean zl, zlo, records zl > zlo
import sys, re, collections
g = collections.OrderedDict()
for path in sys.argv[1:]:
    for line in open(path, errors='replace'):
        if 'a=W' not in line:
            continue
        kv = dict(re.findall(r'(\w+)=(-?\d+)', line))
        if kv.get('rcv') != '1':
            continue
        key = (path.rsplit('/', 1)[-1].split('.')[0], int(kv['ul']), int(kv['rl']), int(kv['uf']), int(kv['rf']), int(kv['sp']), int(kv['m']) > 0)
        e = g.setdefault(key, [0, 0, 0, 0, 0, []])
        e[0] += 1; e[1] += int(kv['s']); e[2] += int(kv['zl']); e[3] += int(kv['zlo']); e[4] += int(kv['zl']) > int(kv['zlo'])
for k, e in g.items():
    n = e[0]
    if n < 20:
        continue
    print("%-16s ul=%4d rl=%4d uf=%d rf=%d sp=%d mid=%d n=%5d s=%6.1f zl=%7.1f zlo=%7.1f zl>zlo=%5d" % (k[0], k[1], k[2], k[3], k[4], k[5], k[6], n, e[1] / n, e[2] / n, e[3] / n, e[4]))
