#!/usr/bin/env python3
# res.py <file> <mode>: resolve the FIRST conflict hunk of <file>.
# modes: ours | theirs | ours+theirs | theirs+ours | file:<path> (replacement text read from path)
import sys
f, mode = sys.argv[1], sys.argv[2]
L = open(f).read().split('\n')
a = next(i for i, l in enumerate(L) if l.startswith('<<<<<<< '))
m = next(i for i in range(a, len(L)) if L[i] == '=======')
b = next(i for i in range(m, len(L)) if L[i].startswith('>>>>>>> '))
ours, theirs = L[a + 1:m], L[m + 1:b]
if mode == 'ours': r = ours
elif mode == 'theirs': r = theirs
elif mode == 'ours+theirs': r = ours + theirs
elif mode == 'theirs+ours': r = theirs + ours
elif mode.startswith('file:'): r = open(mode[5:]).read().rstrip('\n').split('\n')
else: sys.exit('mode?')
open(f, 'w').write('\n'.join(L[:a] + r + L[b + 1:]))
print(f, mode, 'ours', len(ours), 'theirs', len(theirs), '->', len(r))
