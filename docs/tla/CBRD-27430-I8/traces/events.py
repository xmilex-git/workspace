#!/usr/bin/env python3
# events.py <raw trace> <out>: the TLATRACE lines of an instrumented run of #676 in seq order, with each session id
# renamed 1, 2, ... in its order of first appearance (p=0, the server's own steps, stays 0). MemoryImplTrace's cfg
# names those numbers as S.
import re, sys

lines = []
for line in open(sys.argv[1]):
    m = re.search(r'TLATRACE seq=(\d+) (.*)$', line.rstrip('\n'))
    if m:
        lines.append((int(m.group(1)), m.group(2)))
lines.sort()
names = {}
with open(sys.argv[2], 'w') as out:
    for seq, rest in lines:
        m = re.search(r'\bp=(\d+)', rest)
        sid = int(m.group(1))
        if sid != 0 and sid not in names:
            names[sid] = len(names) + 1
        rest = re.sub(r'\bp=\d+', 'p=%d' % names.get(sid, 0), rest)
        out.write('TLATRACE seq=%d %s\n' % (seq, rest))
print('%d events, sessions %s' % (len(lines), names), file=sys.stderr)
