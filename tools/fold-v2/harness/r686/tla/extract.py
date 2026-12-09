#!/usr/bin/env python3
"""extract.py <trace log> <tran index>: the TLATRACE lines of one transaction index, for ReqEndTrace.

Kept: the events of the session threads that ran requests under the index (a session's first request starts
before it has an index: its ReqBegin carries t=-1 or 0 and is kept when the thread's next event is the index's),
and the events other threads logged for the index (a take by the deadlock detector). Dropped: a take that found
nothing due from another thread (the model has no step for it), and everything before the first ReqBegin.
Fields th and ty are dropped; a row write of a pool thread stops the script (the trace spec has no pool events)."""
import re, sys
log, idx = sys.argv[1], sys.argv[2]
ev = []
for l in open(log):
    m = re.search(r'TLATRACE (.*)', l)
    if m:
        f = dict(kv.split('=', 1) for kv in m.group(1).split())
        f['seq'] = int(f['seq'])
        ev.append(f)
ev.sort(key=lambda f: f['seq'])
SESSION = {'ReqBegin', 'EndReset', 'EndX', 'NestBegin', 'EndRestore', 'RecWait'}
sthreads = {f['th'] for f in ev if f['a'] == 'EndReset' and f['t'] == idx}
out = []
for k, f in enumerate(ev):
    a, t, th = f['a'], f['t'], f['th']
    if a == 'WriteCas' and t == idx and th not in sthreads:
        sys.exit('a row write of a pool thread saw a wake due: extend ReqEndTrace first (seq %d)' % f['seq'])
    if a == 'PEndHand' and t == idx:
        if f['ok'] == '1':
            sys.exit('a pool thread handed an epoch over: extend ReqEndTrace first (seq %d)' % f['seq'])
        continue
    if t == idx:
        if a == 'Send' and f['self'] == '0' and f['hit'] == '0':
            continue
        out.append(f)
    elif a == 'ReqBegin' and int(t) <= 0:
        nxt = next((e for e in ev[k + 1:] if e['th'] == th and (e['a'] in SESSION or e['a'] in ('Send', 'WriteCas', 'TxnEnd', 'Undo'))), None)
        if nxt is not None and nxt['t'] == idx and nxt['a'] != 'ReqBegin':
            out.append(f)
first = next((k for k, f in enumerate(out) if f['a'] == 'ReqBegin'), len(out))
n = 0
for f in out[first:]:
    n += 1
    keep = ' '.join('%s=%s' % (k, v) for k, v in f.items() if k not in ('seq', 'th', 'ty', 't'))
    print('TLATRACE seq=%d %s p=s' % (n, keep))
