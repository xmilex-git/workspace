#!/usr/bin/env python3
# syntax.py <worktree> <mode> <target-dir-substr> <file list>: -fsyntax-only for the TUs of the list that the target compiles
import json, subprocess, sys, os, shlex
from concurrent.futures import ThreadPoolExecutor
ws, mode, sub, lst = sys.argv[1:5]
want = {os.path.join(ws, l.strip()) for l in open(lst) if l.strip()}
cc = json.load(open(f'{ws}/build_preset_{mode}/compile_commands.json'))
jobs = [c for c in cc if c['file'] in want and sub in c['command']]
def run(c):
    cmd = c['command']
    a = shlex.split(cmd)
    out = []
    skip = False
    for x in a:
        if skip: skip = False; continue
        if x == '-o': skip = True; continue
        if x == '-c': continue
        out.append(x)
    if out[0] == 'ccache': out = out[1:]
    out += ['-fsyntax-only', '-fmax-errors=8']
    p = subprocess.run(out, cwd=c['directory'], capture_output=True, text=True)
    return c['file'], p.returncode, p.stderr
bad = 0
with ThreadPoolExecutor(8) as ex:
    for f, rc, err in ex.map(run, jobs):
        if rc != 0:
            bad += 1
            print('=== FAIL', os.path.relpath(f, ws))
            print('\n'.join(l for l in err.split('\n') if 'error' in l or 'note: ' in l)[:3000])
print(f'TUs {len(jobs)} failed {bad}')
