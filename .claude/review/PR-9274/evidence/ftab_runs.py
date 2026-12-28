# Python: parse diagdb -d 1 output for one file and count VSID-order runs of the full-then-partial list (regex parsing)
import re, sys
path, vfid = sys.argv[1], sys.argv[2]
sec, on = {'full': [], 'part': []}, False
comp = []
for line in open(path):
    if line.startswith(' Dumping file '):
        on = line.split()[2] == vfid
        continue
    if not on:
        continue
    if 'full table component' in line:
        comp.append(('full', len(sec['full'])))
    for m in re.finditer(r'fully allocated sector: vsid = (\d+)\|(\d+)', line):
        sec['full'].append((int(m.group(1)), int(m.group(2))))
    for m in re.finditer(r'partially allocated sector: \{ vsid = (\d+)\|(\d+), page bitmap = (0x[0-9a-f]+)', line):
        sec['part'].append((int(m.group(1)), int(m.group(2)), int(m.group(3), 16)))
full = sec['full']; part = [(v, s) for v, s, b in sec['part']]
nonempty_part = [(v, s) for v, s, b in sec['part'] if b]
def runs(seq):
    return 1 + sum(1 for a, b in zip(seq, seq[1:]) if b < a) if seq else 0
print('full entries', len(full), 'components start at', [i for _, i in comp])
print('partial entries', len(part), 'nonempty', len(nonempty_part))
head = full + part
print('head order (full then partial): ascending runs =', runs(head), '; nonempty-only runs =', runs(full + nonempty_part))
print('develop order (sorted): runs =', runs(sorted(head)))
for i, (a, b) in enumerate(zip(head, head[1:])):
    if b < a:
        print(f'  descent at list index {i+1}: {a} -> {b}')
print('first 3 head:', head[:3], 'first 3 sorted:', sorted(head)[:3])
print('lowest/highest full comp1:', min(full[:comp[1][1]]) if len(comp) > 1 else None, max(full[:comp[1][1]]) if len(comp) > 1 else None)
if len(comp) > 1:
    c2 = full[comp[1][1]:]
    print('comp2 min/max', min(c2), max(c2), 'sorted within comp2:', c2 == sorted(c2), 'comp1 sorted:', full[:comp[1][1]] == sorted(full[:comp[1][1]]))
