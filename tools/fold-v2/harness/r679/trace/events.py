#!/usr/bin/env python3
"""events.py <raw log> <broker name> [corrupt] > <trace log>
Turns the TLATRACE lines of the instrumented build (map ticket #679, StatusRows) into the events the trace spec
reads: sessions of <broker> are numbered 1.. in the order of their tokens (the model's session number is its
token's rank), events of other sessions are dropped, and seq becomes the rank of the event's clock value.
With "corrupt", the text of the first copied BUSY row is changed to another request's (the reject run)."""
import re, sys
raw, broker = sys.argv[1], sys.argv[2]
corrupt = len(sys.argv) > 3 and sys.argv[3] == "corrupt"
evs = []
for line in open(raw, errors="replace"):
    i = line.find("TLATRACE")
    if i < 0:
        continue
    f = dict(kv.split("=", 1) for kv in line[i:].split()[1:])
    f["seq"] = int(f["seq"])
    evs.append(f)
evs.sort(key=lambda f: f["seq"])
toks = sorted({int(f["tok"]) for f in evs if f["a"] == "SNew" and f.get("br") == broker})
rank = {t: n + 1 for n, t in enumerate(toks)}
out = []
for f in evs:
    a = f["a"]
    if "tok" in f:
        if int(f["tok"]) not in rank:
            continue
        f["s"] = rank[int(f["tok"])]
    if a in ("RReply",):
        f["last"] = rank.get(int(f["last"]), 0)
    if a in ("RReply", "LTake"):
        f["after"] = rank.get(int(f["after"]), 0)
    for k in ("tok", "br"):
        f.pop(k, None)
    out.append(f)
if corrupt:
    for f in out:
        if f["a"] == "RRow" and f.get("st") == "1":
            f["text"] = int(f["text"]) + 1
            break
    else:
        sys.exit("no BUSY row to corrupt")
for n, f in enumerate(out, 1):
    f["seq"] = n
    print("TLATRACE " + " ".join(f"{k}={f[k]}" for k in ["seq", "a", "p"] + [k for k in f if k not in ("seq", "a", "p")]))
print(f"sessions={len(toks)} events={len(out)}", file=sys.stderr)
