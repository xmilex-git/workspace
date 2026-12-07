#!/usr/bin/env python3
# syntax-x.py <files...>: syntax-check opt683 worktree TUs with the base worktree's release compile commands
import json, subprocess, sys, shlex, os
B='/home/cubrid/dev/cubrid-worktree/cas-fold-v2-opt683-base'; W='/home/cubrid/dev/cubrid-worktree/cas-fold-v2-opt683'
cc=json.load(open(B+'/build_preset_release/compile_commands.json'))
want={B+'/'+f for f in sys.argv[1:]}
bad=n=0
for c in cc:
    if c['file'] not in want: continue
    a=shlex.split(c['command'].replace(B+'/src', W+'/src')); out=[]; skip=False
    for x in a:
        if skip: skip=False; continue
        if x=='-o': skip=True; continue
        if x=='-c': continue
        out.append(x)
    if out[0].endswith('ccache'): out=out[1:]
    p=subprocess.run(out+['-fsyntax-only','-fmax-errors=8'],cwd=c['directory'],capture_output=True,text=True); n+=1
    tgt=[x for x in a if x.startswith('-D') and 'MODE' in x]
    if p.returncode: bad+=1; print('=== FAIL',c['file'][len(B)+1:],tgt); print('\n'.join(l for l in p.stderr.split('\n') if 'error' in l or 'warning' in l)[:2500])
print(f'TUs {n} failed {bad}')
