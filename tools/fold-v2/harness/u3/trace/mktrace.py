#!/usr/bin/env python3
# mktrace.py <out dir> <Name>=<run dir>:<node> ...: the TLATRACE lines of one node of a recorded run
# (trace_u3.sh), split by model into <out dir>/<Name>.<Module>.log. The lines of every process of the node are
# merged by seq (one clock). What each model reads:
#   HaGroupImpl  the control plane's events, as they are
#   ApplySlots   the applier state table, up to the first time the server leaves active or to-be-active (the
#                model has no way back to standby)
#   ApplyOwner   the owner record
#   CopyLogFd    the receiver's descriptors and the server's lookups of its active log; a lookup's file becomes
#                r=own (the server's own log volume directory) or r=copy
import glob, os, re, sys

EVENTS = {
    'HaGroupImpl': {'UserStart', 'Restart', 'UserStop', 'MasterRecv', 'MasterSeesServerGone', 'MasterEscalate',
                    'ServerRegister', 'ServerRecv', 'GroupEnd', 'QSend', 'ServerSeesMasterGone', 'ServerShutdown'},
    'ApplySlots': {'AppStart', 'AppEnd', 'Notify', 'NotifySame', 'ChangeState'},
    'ApplyOwner': {'EnvRecord', 'EnvClear', 'AppStart', 'AppEnd', 'LockEnter', 'LockCheck', 'LockWrite', 'UnlockEnter', 'UnlockClear',
                   'UnlockRelease'},
    'CopyLogFd': {'ReceiverOpen', 'ReceiverClose', 'ServerLookup'},
}
OWN_DIR = '/home/CUBRID/databases/hadb/'


def fields(line):
    i = line.find('TLATRACE')
    return dict(tok.split('=', 1) for tok in line[i + 8:].split())


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for arg in sys.argv[2:]:
        name, where = arg.split('=', 1)
        run, node = where.rsplit(':', 1)
        evs = []
        for path in glob.glob('%s/n%s/CUBRID/log/tlatrace/tlatrace.*.log' % (run, node)):
            pid = path.rsplit('.', 2)[1]
            for line in open(path, errors='replace'):
                if 'TLATRACE' in line:
                    e = fields(line)
                    e['_pid'] = pid
                    evs.append(e)
        evs.sort(key=lambda e: int(e['seq']))
        # the applier state table is memory of one server process: each process is a run of ApplySlots of its own
        procs = []
        for e in evs:
            if e['a'] in EVENTS['ApplySlots'] and e['_pid'] not in procs:
                procs.append(e['_pid'])
        todo = [(m, name, None) for m in EVENTS if m != 'ApplySlots']
        todo += [('ApplySlots', name if k == 0 else '%sP%d' % (name, k + 1), pid) for k, pid in enumerate(procs)]
        for module, tname, only_pid in todo:
            names = EVENTS[module]
            rows = []
            for e in evs:
                if e['a'] not in names or (only_pid is not None and e['_pid'] != only_pid):
                    continue
                e = dict(e)
                e.pop('_pid')
                if module == 'ApplySlots' and e['a'] == 'ChangeState' and e['from'] in ('active', 'to-be-active') \
                        and e['srv'] not in ('active', 'to-be-active'):
                    break
                if module == 'CopyLogFd':
                    if e['a'] == 'ServerLookup':
                        e['r'] = 'own' if e.pop('l').startswith(OWN_DIR) else 'copy'
                    e.pop('l', None)
                    e.pop('vol', None)
                rows.append(e)
            path = '%s/%s.%s.log' % (out, tname, module)
            with open(path, 'w') as f:
                for e in rows:
                    f.write('TLATRACE ' + ' '.join('%s=%s' % kv for kv in e.items()) + '\n')
            print('%s %s: %d events' % (tname, module, len(rows)))


main()
