import sys
for f in sys.argv[1:]:
    prev = {}; cur = None; out = []
    for line in open(f):
        if line.startswith('step'):
            if cur is not None:
                out.append((hdr, {k: v for k, v in cur.items() if prev.get(k) != v})); prev = cur
            hdr = line.split()[1:4]; cur = {}
        elif line.startswith('  ') and '=' in line and cur is not None:
            k, v = line.strip().split('=', 1); cur[k] = v
    out.append((hdr, {k: v for k, v in cur.items() if prev.get(k) != v}))
    print('==', f)
    for h, d in out[1:]:
        d = {k: v for k, v in d.items() if not k.startswith(('pc.', 'ops.', 'kind.'))}
        print('  ', h[0], h[1], h[2], ' '.join(f'{k}={v}' for k, v in sorted(d.items())))
