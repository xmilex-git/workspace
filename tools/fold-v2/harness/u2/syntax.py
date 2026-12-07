#!/usr/bin/env python3
# syntax.py <worktree> <mode>: -fsyntax-only for the TUs this ticket changed, in every library that compiles them
# (flashback_cl.c and checksumdb.c in the server library, checksumdb.c in the SA library borrow a sibling's command
# until cmake reruns)
import json, subprocess, sys, os, shlex
from concurrent.futures import ThreadPoolExecutor
ws, mode = sys.argv[1:3]
E = ws + '/src/executables/'
# what the ticket changed (against the commit before it), and the TUs it adds to a library, which borrow the
# command of a sibling (util_common.c) until cmake reruns
BASE = '218feba273'
files = [f for f in subprocess.run(['git', '-C', ws, 'diff', '--name-only', BASE], capture_output=True,
                                   text=True).stdout.split() if f.endswith(('.c', '.cpp'))]
ADDED = {'cubrid': ['src/executables/compactdb_cl.c', 'src/executables/compactdb_common.c', 'src/loaddb/load_db.c', 'src/loaddb/load_object.c',
                    'src/executables/unloaddb.c', 'src/executables/unload_object.c',
                    'src/executables/unload_object_file.c', 'src/executables/unload_schema.c',
                    'src/executables/file_hash.c', 'src/executables/extract_schema.cpp'],
         'sa': ['src/executables/compactdb_cl.c']}
only = set(sys.argv[3:])
want = {os.path.join(ws, f) for f in files}
cc = json.load(open(f'{ws}/build_preset_{mode}/compile_commands.json'))
def libof(cmd):
    a = shlex.split(cmd)
    return a[a.index('-o') + 1].split('/')[0]
jobs = [(c['file'], c['directory'], c['command']) for c in cc if c['file'] in want]
have = {(f, libof(cmd)) for f, d, cmd in jobs}
for c in cc:
    lib = libof(c['command'])
    if c['file'] == E + 'util_common.c' and lib in ADDED:
        for f in ADDED[lib]:
            if os.path.join(ws, f) in want and (os.path.join(ws, f), lib) not in have:
                cmd = c['command'].replace('src/executables/util_common.c', f).replace('util_common.c', os.path.basename(f))
                if f.endswith('.cpp'):
                    continue
                jobs.append((os.path.join(ws, f), c['directory'], cmd))
if only:
    jobs = [j for j in jobs if os.path.basename(j[0]) in only]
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
