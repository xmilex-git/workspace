#!/usr/bin/env python3
# obs.py <smoke log>: the OBS lines of a smoke_u2.sh log in a form two runs can be compared in. The lines of a
# transaction list are dropped where a run shows the tool that is being watched (its own row differs by timing).
import sys
for line in open(sys.argv[1], errors='replace'):
    # a load worker that the interrupt reaches first adds its own error line: with or without it by the moment,
    # before the move too (the release baseline has it, the optdebug one has not)
    if line.startswith('OBS ') and line.rstrip() != 'OBS ld50 err: Line N:Has been interrupted.':
        sys.stdout.write(line)
