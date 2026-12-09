#!/usr/bin/env python3
"""trace_cut.py <raw trace> <tran index> > <log>: the events of the session the kill or the shutdown met under the
transaction index, from the first request its thread read to its end of file, and the killer's, the shutdown's and the
aborter's events for that index after it. The requests of the session's login (before its first Read) and of its
retirement (after its Eof) are cut: KillWake has neither."""
import re, sys
SESSION = {"Read", "Eof", "Enter", "Check", "Leave", "Sleep", "Woken", "SleepOver", "Reply"}
ev = [l.rstrip("\n") for l in open(sys.argv[1]) if re.search(r" tr=%s( |$)" % sys.argv[2], l)]
act = [re.search(r" a=(\w+)", l).group(1) for l in ev]
eofs = [k for k, a in enumerate(act) if a == "Eof"]
# the session the kill (or the shutdown) met: the index is given to another session afterwards
marks = [k for k, a in enumerate(act) if a in ("KShut", "XIntr")]
mark = marks[0] if marks else len(ev)
after = [k for k in eofs if k > mark]
before = [k for k in eofs if k < mark]
last = after[0] if after else len(ev)   # no end of file: the server stopped under the session
prev = before[-1] if before else -1
nxt = after[1] if len(after) > 1 else len(ev)
start = next(k for k in range(prev + 1, len(ev)) if act[k] == "Read")
# stop where the index's next session starts reading
stop = next((k for k in range(last + 1, len(ev)) if act[k] == "Read"), len(ev))
for k in range(start, stop):
    if k <= last or act[k] not in SESSION:
        who = "s" if act[k] in SESSION else {"K": "k", "A": "a", "X": "x"}[act[k][0]]
        print(re.sub(r" tr=\d+", " p=" + who, ev[k]))
