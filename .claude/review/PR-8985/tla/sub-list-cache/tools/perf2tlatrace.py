#!/usr/bin/env python3
# usage: perf2tlatrace.py <perf script output> > <run>.log
#
# Turns the perf uprobe events of the CI head build (257f19e567, optdebug; probes p8u_* listed in MAP.md)
# into TLATRACE lines, one per SubListCache action the run took. Events are in perf's time order; the
# probes of one call fire on one thread back to back, so a group is the run of events of one thread
# with no event of another thread in between.
#   p8u_new  t lent           -> SubUpdate new=1 (the update created the entry and put t on it)
#   p8u_upd  t lent ta        -> SubUpdate new=0 reg=(ta == 0) (the entry of the key was in the hash)
#   p8u_lk   t lent registered=0 -> SubHit (the lookup of a subquery's own query)
#   p8u_lk   t lent registered!=0 -> MainLookup reg=(a p8u_add of the same entry follows on the thread)
#   p8u_add  lent             -> MainAdd
#   p8u_qlent t + p8u_endm(lent, marker=0) -> one use of a list_ent ends; a run of them -> EndLents
#   p8u_endm(lent, 0) without p8u_qlent -> a recorded use ends; a run of them -> EndQ
#   p8u_endm(lent, 1) -> CommitInv (a run of them)
#   p8u_del data -> the entry the preceding end touched is deleted
# Entries are named e1, e2, ... and their keys k1, k2, ... in the order the run first shows them;
# tran indexes are named t<index>.
import re
import sys

ev = []
for line in open(sys.argv[1]):
    m = re.match(r'\s*\S+\s+(\d+)\s+\[\d+\]\s+([\d.]+):\s+probe_libcubrid:(p8u_\w+):\s+\(\S+\)\s*(.*)$', line)
    if not m:
        continue
    tid, ts, name, rest = m.groups()
    f = dict(kv.split('=', 1) for kv in rest.split() if '=' in kv)
    ev.append((tid, name, f))

names = {}
def ent(addr):
    if addr not in names:
        names[addr] = 'e%d' % (len(names) + 1)
    return names[addr]
def key(e):
    return 'k' + e[1:]

out = []
deleted = set()
i = 0
last_tran = {}
while i < len(ev):
    tid, name, f = ev[i]
    if name == 'p8u_ctw':
        last_tran[tid] = f['tran_index']
        i += 1
        continue
    if 'tran_index' in f:
        last_tran[tid] = f['tran_index']
    t = 't' + last_tran.get(tid, '?')
    if name == 'p8u_new':
        e = ent(f['lent']); deleted.discard(f['lent'])
        out.append(dict(a='SubUpdate', p=t, e=e, k=key(e), new=1, reg=1))
        i += 1
    elif name == 'p8u_upd':
        e = ent(f['lent'])
        out.append(dict(a='SubUpdate', p=t, e=e, k=key(e), new=0, reg=int(int(f['last_ta_idx'], 0) == 0)))
        i += 1
    elif name == 'p8u_lk':
        e = ent(f['lent'])
        if int(f['registered'], 16) == 0:
            out.append(dict(a='SubHit', p=t, e=e, k=key(e)))
            i += 1
        else:
            reg = int(i + 1 < len(ev) and ev[i + 1][0] == tid and ev[i + 1][1] == 'p8u_add'
                      and ev[i + 1][2]['lent'] == f['lent'])
            out.append(dict(a='MainLookup', p=t, e=e, k=key(e), reg=reg))
            i += 1
    elif name == 'p8u_add':
        out.append(dict(a='MainAdd', p=t, e=ent(f['lent'])))
        i += 1
    elif name in ('p8u_qlent', 'p8u_endm'):
        # a run of end-use calls of one thread and one kind
        kind = None
        n = freed = uaf = 0
        while i < len(ev) and ev[i][0] == tid and ev[i][1] in ('p8u_qlent', 'p8u_endm', 'p8u_end', 'p8u_del'):
            nm, ff = ev[i][1], ev[i][2]
            if nm == 'p8u_qlent':
                k2 = 'lent'
                if kind is not None and kind != k2:
                    break
                kind = k2
                i += 1
                continue
            if nm == 'p8u_endm':
                k2 = 'inv' if int(ff['marker'], 0) == 1 else (kind if kind == 'lent' and ev[i - 1][1] == 'p8u_qlent' else 'rec')
                if kind is not None and kind != k2:
                    break
                kind = k2
                n += 1
                if ff['lent'] in deleted:
                    uaf = 1
                i += 1
                continue
            if nm == 'p8u_end':
                last_tran[tid] = ff['tran_index']
                i += 1
                continue
            if nm == 'p8u_del':
                if ff['data'] not in deleted:
                    freed += 1
                deleted.add(ff['data'])
                i += 1
                continue
        t = 't' + last_tran.get(tid, '?')
        a = {'lent': 'EndLents', 'rec': 'EndQ', 'inv': 'CommitInv'}[kind]
        out.append(dict(a=a, p=t, n=n, freed=freed, uaf=uaf))
    else:
        i += 1

for s, r in enumerate(out, 1):
    print('TLATRACE seq=%d ' % s + ' '.join('%s=%s' % (k, v) for k, v in r.items()))
