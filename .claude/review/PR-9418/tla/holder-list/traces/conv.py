#!/usr/bin/env python3
# usage: conv.py Op=log[:class_oid[:edit]] ... > LockHoldersTraceData.tla
# Python: turns the list fields of the TLATRACE lines into TLA+ sequences. It keeps the events of one class resource (the
# one with the most events without an oid) up to its last quiet point, and applies a corruption: swap=N or drop=N.
import collections, sys
MODES = {"SCHS": "SCHS", "SCHM": "SCHM"}
def rows(path):
    out = []
    for l in open(path, errors="replace"):
        if l.startswith("TLATRACE "):
            f = dict(t.split("=", 1) for t in l.split()[1:])
            f["seq"] = int(f["seq"]); out.append(f)
    return sorted(out, key=lambda f: f["seq"])
def seq(s, keys):
    if s == "-": return "<<>>"
    r = []
    for e in s.split(","):
        v = e.split(":"); v[0] = "t" + v[0]
        r.append("[" + ", ".join('%s |-> "%s"' % (k, x) for k, x in zip(keys, v)) + "]")
    return "<<" + ", ".join(r) + ">>"
print("------------------------ MODULE LockHoldersTraceData ------------------------\nEXTENDS Sequences")
for arg in sys.argv[1:]:
    op, rest = arg.split("=", 1); part = rest.split(":")
    ev = [f for f in rows(part[0]) if f["a"] not in ("Look", "Pause")]
    oid = part[1] if len(part) > 1 and part[1] else collections.Counter(f["r"] for f in ev if f["a"] in ("Block", "Wake")).most_common(1)[0][0]
    ev = [f for f in ev if f["r"] == oid]
    if len(part) > 2:
        kind, n = part[2].split("="); n = int(n)
        if kind == "swap": ev[n - 1], ev[n] = ev[n], ev[n - 1]
        else: del ev[n - 1]
    recs = []
    for f in ev:
        a = f["a"]
        if a == "Block": a = "BlockConv" if f["x"] == "conv" else "BlockNew"
        if a == "Wake": recs.append('[a |-> "Wake", p |-> "%s"]' % f["p"]); continue
        recs.append('[a |-> "%s", p |-> "%s", req |-> "%s", tg |-> "%s", tw |-> "%s", h |-> %s, w |-> %s]' % (
            a, f["p"], f["req"], f["th_"], f["tw"], seq(f["H"], "tgb"), seq(f["W"], "tb")))
    print("\\* %s: class %s, %d events, %s" % (op, oid, len(recs), dict(collections.Counter(r.split('"')[1] for r in recs))))
    print("%s == <<\n  %s\n>>" % (op, ",\n  ".join(recs)))
print("=============================================================================")
