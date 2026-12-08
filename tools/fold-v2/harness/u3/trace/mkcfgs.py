#!/usr/bin/env python3
# mkcfgs.py <spec dir> <Name>:<peer host> ...: the witness-trace cfgs of the recorded runs (one per run and model)
# and the reject cfgs of mkreject.py's corrupted runs. CopyLogFd's "peers" are the descriptors of the data module.
import re, sys
d = sys.argv[1].rstrip('/') + '/'
hdr = '\\* expect: violation TraceNotDone\n\\* deadlock-off: trace\n\\* tlc: -difftrace\nSPECIFICATION TSpec\n'
rej = '\\* expect: pass\n\\* deadlock-off: the trace spec stops where the corrupted run leaves the spec; that stop is the rejection\nSPECIFICATION TSpec\n'
tail = 'INVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n'
fds = sorted(set(re.findall(r'p \|-> "(fd[0-9]+)"', open(d + 'CopyLogFdTraceData.tla').read())))


def consts(module, peer):
    if module == 'HaGroupImpl':
        return ('CONSTANTS Groups = {"copylogdb_hadb_%s", "applylogdb_hadb_%s"}  MaxGen = 12  MaxFail = 12  MaxSCrash = 4  '
                'MaxMCrash = 2  MaxUser = 16  MaxShut = 4  Key <- KeyOwn  Mutant = "none"\n' % (peer, peer))
    if module == 'ApplySlots':
        return 'CONSTANTS Peers = {"hadb_%s"}  N = 1  MaxInc = 12  Mutant = "none"\n' % peer
    if module == 'ApplyOwner':
        return 'CONSTANTS Peers = {"hadb_%s"}  MaxEnd = 12  Mutant = "none"\n' % peer
    return 'CONSTANTS Peers = {%s}  Mutant = "none"\n' % ', '.join('"%s"' % f for f in fds)


def kebab(name):
    return re.sub(r'(?<!^)([A-Z])', r'-\1', name).lower()


for arg in sys.argv[2:]:
    name, peer = arg.split(':')
    for module in ('HaGroupImpl', 'ApplySlots', 'ApplyOwner', 'CopyLogFd'):
        if name.startswith('Reject'):
            if not re.search(r'^%s == <<' % name, open(d + module + 'TraceData.tla').read(), re.M):
                continue
            open(d + '%sTrace.reject-%s.cfg' % (module, kebab(name[6:])), 'w').write(
                rej + consts(module, peer) + 'CONSTANT TraceLog <- %s\n' % name + tail)
        elif re.search(r'^%s == <<' % name, open(d + module + 'TraceData.tla').read(), re.M):
            open(d + '%sTrace.witness-trace-%s.cfg' % (module, kebab(name)), 'w').write(
                hdr + consts(module, peer) + 'CONSTANT TraceLog <- %s\n' % name + tail)
