#!/usr/bin/env python3
# mkreject.py <traces dir>: corrupted copies of accepted runs, which the trace specs must refuse (cubrid-tla
# TRACE.md). Events get new seq numbers in their new order.
import sys

d = sys.argv[1].rstrip('/') + '/'


def load(name):
    return [l.rstrip('\n') for l in open(d + name) if 'TLATRACE' in l]


def save(name, lines):
    out = []
    for i, l in enumerate(lines, 1):
        toks = [t for t in l.split() if not t.startswith('seq=') and t != 'TLATRACE']
        out.append('TLATRACE seq=%d %s' % (i, ' '.join(toks)))
    open(d + name, 'w').write('\n'.join(out) + '\n')
    print(name, len(out), 'events')


def first(lines, *needles, start=0):
    for i in range(start, len(lines)):
        if all(n in lines[i] for n in needles):
            return i
    sys.exit('no line with %r' % (needles,))


# HaGroupImpl: the server's "started" notice never left the queue, yet cub_master read it
h = load('BasicN2.HaGroupImpl.log')
i = first(h, 'a=QSend', 't=started')
save('RejectDroppedQSend.HaGroupImpl.log', h[:i] + h[i + 1:])
# HaGroupImpl: a group ends before cub_master asked the server to start it
h = load('BasicN2.HaGroupImpl.log')
i = first(h, 'a=ServerRecv', 't=start')
j = first(h, 'a=GroupEnd', start=i)
save('RejectEndBeforeStart.HaGroupImpl.log', h[:i] + [h[j]] + h[i:j] + h[j + 1:])
# HaGroupImpl: the stop request reached the server before cub_master deregistered the entry
h = load('BasicN2.HaGroupImpl.log')
i = first(h, 'a=UserStop')
j = first(h, 'a=ServerRecv', 't=stop', start=i)
save('RejectStopBeforeDereg.HaGroupImpl.log', h[:i] + [h[j]] + h[i:j] + h[j + 1:])
# ApplySlots: the server is active at once although its applier has not said done
a = load('BasicN1.ApplySlots.log')
i = first(a, 'a=ChangeState', 'req=active')
a[i] = a[i].replace('srv=to-be-active', 'srv=active')
save('RejectPromotedEarly.ApplySlots.log', a)
# ApplyOwner: the record is written before it was read
o = load('BasicN2.ApplyOwner.log')
i = first(o, 'a=LockCheck')
j = first(o, 'a=LockWrite', start=i)
save('RejectWriteBeforeCheck.ApplyOwner.log', o[:i] + [o[j]] + o[i:j] + o[j + 1:])
# CopyLogFd: a lookup of the server's active log is answered with a copy log
c = load('BasicN2.CopyLogFd.log')
i = first(c, 'a=ServerLookup')
c[i] = c[i].replace('r=own', 'r=copy')
save('RejectLookupCopy.CopyLogFd.log', c)
