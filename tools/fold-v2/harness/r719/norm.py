import sys
# drop TIMER items; in the extract run drop the items up to and with the marker DDL when it is there
# (find_lsa (T0) starts at a log page, which may hold earlier records)
lines = [l for l in open(sys.argv[1]).read().splitlines() if not l.endswith(' TIMER')]
mark = [i for i, l in enumerate(lines) if l.startswith('OBS extract item') and 'stmt=create table m0' in l]
if mark:
    lines = [l for i, l in enumerate(lines) if not (l.startswith('OBS extract item') and i <= mark[0])]
print('\n'.join(lines))
