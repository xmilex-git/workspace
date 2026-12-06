#!/usr/bin/env python3
# syntax.py <worktree> <mode>: -fsyntax-only for the TUs this ticket changed, in every library that compiles them
# (util_cs.c in the server library and csql_wire.c in the SA library borrow a sibling's command until cmake reruns)
import json, subprocess, sys, os, shlex
from concurrent.futures import ThreadPoolExecutor
ws, mode = sys.argv[1:3]
E = ws + '/src/executables/'
files = ['src/broker/cas_csql.cpp', 'src/communication/network_interface_cl.c', 'src/connection/adoption.cpp',
         'src/connection/driver_session.cpp', 'src/executables/csql_wire.c', 'src/executables/util_cs.c',
         'src/executables/util_admin.c', 'src/executables/csql.c']
want = {os.path.join(ws, f) for f in files}
cc = json.load(open(f'{ws}/build_preset_{mode}/compile_commands.json'))
def libof(cmd):
    a = shlex.split(cmd)
    return a[a.index('-o') + 1].split('/')[0]
jobs = [(c['file'], c['directory'], c['command']) for c in cc if c['file'] in want]
have = {(f, libof(cmd)) for f, d, cmd in jobs}
for c in cc:
    lib = libof(c['command'])
    if c['file'] == E + 'util_common.c' and lib == 'cubrid' and (E + 'util_cs.c', lib) not in have:
        jobs.append((E + 'util_cs.c', c['directory'], c['command'].replace('util_common.c', 'util_cs.c')))
    if c['file'] == E + 'csql_support.c' and lib == 'sa' and (E + 'csql_wire.c', lib) not in have:
        jobs.append((E + 'csql_wire.c', c['directory'], c['command'].replace('csql_support.c', 'csql_wire.c')))
def run(j):
    f, d, cmd = j
    a = shlex.split(cmd); out = []; skip = False
    for x in a:
        if skip: skip = False; continue
        if x == '-o': skip = True; continue
        if x == '-c': continue
        out.append(x)
    if out[0].endswith('ccache'): out = out[1:]
    out += ['-fsyntax-only', '-fmax-errors=0'] if mode == 'optdebug' else ['-c', '-o', '/dev/null', '-fmax-errors=0']
    p = subprocess.run(out, cwd=d, capture_output=True, text=True)
    return f, libof(cmd), p.returncode, p.stderr
bad = 0
with ThreadPoolExecutor(12) as ex:
    for f, d, rc, err in ex.map(run, jobs):
        tag = d + ':' + os.path.relpath(f, ws)
        lines = [l for l in err.split('\n') if 'error' in l or 'warning' in l]
        if rc != 0 or lines:
            bad += rc != 0
            print('===', 'FAIL' if rc else 'WARN', tag)
            print('\n'.join(lines[:40]))
print(f'TUs {len(jobs)} failed {bad}')
