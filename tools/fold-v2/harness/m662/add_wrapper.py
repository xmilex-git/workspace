#!/usr/bin/env python3
"""Make memory_wrapper.hpp the last include of each given file (the rule of check.yml's memory-monitor-check).
usage: add_wrapper.py <worktree> <file>...   prints file, line of the wrapper, and a note when the place needs a look"""
import re, sys
W = sys.argv[1]
XXX = '// XXX: SHOULD BE THE LAST INCLUDE HEADER\n'
INC = '#include "memory_wrapper.hpp"\n'
for f in sys.argv[2:]:
    p = W + '/' + f
    L = open(p, encoding='utf-8', errors='surrogateescape').read().split('\n')
    L = [x + '\n' for x in L[:-1]] + ([L[-1]] if L[-1] else [])
    out = []
    for x in L:                       # drop an existing wrapper include and its comment
        if re.match(r'#include\s+"memory_wrapper\.hpp"', x):
            if out and out[-1] == XXX:
                out.pop()
            continue
        out.append(x)
    L = out
    last = max(i for i, x in enumerate(L)
               if x.startswith('#include') and not re.search(r'strict_warnings_(on|off)\.hpp', x))
    depth = 0
    for x in L[:last + 1]:
        s = x.lstrip()
        if re.match(r'#\s*if', s): depth += 1
        elif re.match(r'#\s*endif', s): depth -= 1
    at = last + 1
    note = ''
    while depth > 0:                  # leave the conditional the last include sits in
        s = L[at].lstrip()
        if re.match(r'#\s*if', s): depth += 1
        elif re.match(r'#\s*endif', s): depth -= 1
        at += 1
        note = ' (after #endif)'
    if any(x.startswith('#include') and 'strict_warnings' not in x for x in L[at:]):
        note += ' INCLUDE-AFTER'
    L[at:at] = [XXX, INC]
    open(p, 'w', encoding='utf-8', errors='surrogateescape').write(''.join(L))
    print(f'{f}:{at + 2}{note}')
