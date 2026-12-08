#!/usr/bin/env python3
# syntax.py <worktree>: optdebug -fsyntax-only and release real compile (-o /dev/null) of adoption.cpp (cubrid-build P8)
import json, subprocess, sys, shlex
ws = sys.argv[1]; f = ws + '/src/connection/adoption.cpp'; bad = 0
for mode in ('optdebug', 'release'):
    for c in json.load(open(f'{ws}/build_preset_{mode}/compile_commands.json')):
        if c['file'] != f: continue
        a = shlex.split(c['command']); i = a.index('-o'); lib = a[i + 1].split('/')[0]
        if mode == 'optdebug': a = a[:i] + a[i + 2:] + ['-fsyntax-only', '-fmax-errors=0']
        else: a[i + 1] = '/dev/null'
        r = subprocess.run(a, cwd=c['directory'], capture_output=True, text=True)
        print(mode, lib, 'rc', r.returncode, r.stderr[-2000:]); bad += r.returncode != 0
sys.exit(bad)
