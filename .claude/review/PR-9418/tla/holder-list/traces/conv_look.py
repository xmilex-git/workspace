#!/usr/bin/env python3
# usage: conv_look.py Op=log:class_oid:tran[:flip=N] ... > HolderLookTraceData.tla
# Python: selects from the TLATRACE lines. Events of one transaction on one class; a conversion is not a step of HolderLook.
import sys
print("------------------------- MODULE HolderLookTraceData -------------------------\nEXTENDS Naturals")
for arg in sys.argv[1:]:
    op, rest = arg.split("=", 1); part = rest.split(":")
    ev = []
    for l in open(part[0], errors="replace"):
        if l.startswith("TLATRACE "):
            f = dict(t.split("=", 1) for t in l.split()[1:])
            if f["r"] == part[1] and f["p"] == part[2]: ev.append((int(f["seq"]), f))
    ev = [f for _, f in sorted(ev, key=lambda e: e[0])]
    out, conv = [], False
    for f in ev:
        a = f["a"]
        if a == "Block": conv = f["x"] == "conv"
        if a in ("Conv", "CleanH", "Pause", "Demote") or (a in ("Block", "Wake") and conv): continue
        out.append(dict(a=a, th=f["th"], x=f.get("x", "-")))
    if len(part) > 3:
        n = int(part[3].split("=")[1]); out[n - 1]["x"] = "found" if out[n - 1]["x"] == "none" else "none"
    print("%s == <<\n  %s\n>>" % (op, ",\n  ".join('[a |-> "%s", th |-> "w%s", x |-> "%s"]' % (o["a"], o["th"], o["x"]) for o in out)))
print("=============================================================================")
