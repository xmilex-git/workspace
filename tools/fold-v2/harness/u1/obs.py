#!/usr/bin/env python3
# obs.py <smoke log>: the OBS lines of a smoke_u1.sh log in a form two runs can be compared in. The lines of a
# transaction list are dropped where a run shows the tool that is being watched (its own row differs by timing).
import sys
for line in open(sys.argv[1], errors='replace'):
    if line.startswith('OBS '):
        sys.stdout.write(line)
