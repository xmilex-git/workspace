#!/usr/bin/env python3
"""name_requests.py <network_interface_cl.c> [--write]: gives every enter_server () call the NET_SERVER_* code the
CS branch of the same function sends (map ticket #686). Prints the sites it cannot decide."""
import re, sys
p = sys.argv[1]; write = '--write' in sys.argv
L = open(p).read().split('\n')
cs_start = None; codes = []; out = 0; bad = 0
for i, l in enumerate(L):
    if re.match(r'#if\s+defined\s*\(\s*CS_MODE\s*\)', l):
        cs_start = i; codes = []
    m = re.findall(r'\bNET_SERVER_[A-Z0-9_]+', l)
    if cs_start is not None and m:
        codes += [c for c in m if c not in codes]
    if re.match(r'^[a-z].*\)$', l) or l == '}':
        pass
    if 'enter_server ();' in l and 'static' not in l:
        if len(codes) == 1:
            L[i] = l.replace('enter_server ();', 'enter_server (%s);' % codes[0]); out += 1
        else:
            bad += 1; print('UNDECIDED line %d codes=%s: %s' % (i + 1, codes, l.strip()))
    if l == '}':
        cs_start = None; codes = []
print('named %d undecided %d' % (out, bad))
if write:
    open(p, 'w').write('\n'.join(L))
