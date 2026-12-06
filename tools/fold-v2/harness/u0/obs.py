#!/usr/bin/env python3
# obs.py <smoke log>: the OBS lines of a smoke_u0.sh log in a form two runs can be compared in. lockdb prints the
# lock table in hash order, which differs from run to run: the lines of each lockdb case are sorted. memmon's
# per-file lines are dropped.
import sys, re
lockdb = re.compile(r'^OBS (lock\d|err[34]) (out|file): ')
groups = {}
order = []
for line in open(sys.argv[1], errors='replace'):
    if not line.startswith('OBS ') or (line.startswith('OBS mem1 out: ') and ' Bytes(' in line):
        continue	# memmon's top allocators differ with the build and with use_system_malloc
    m = lockdb.match(line)
    key = m.group(0) if m else None
    if key is None:
        order.append(line)
    else:
        if key not in groups:
            groups[key] = []
            order.append(key)
        groups[key].append(line)
for item in order:
    if item in groups:
        sys.stdout.writelines(sorted(groups[item]))
    else:
        sys.stdout.write(item)
