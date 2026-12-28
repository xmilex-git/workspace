#!/usr/bin/env python3
"""Turn the raw TLATRACE log of the instrumented PR 8943 build (f2e1437476) into the event log ArchiveHoldTrace consumes.

usage: normalize.py <raw.log> <out.log> <consts.txt>

- archives: model archive = real archive number - (last_deleted_arv_num at Boot); a page maps to the archive whose
  [first, last] page range (Arch events) holds it, a page past every archive to the next archive (the active log);
- tran indices: the real indices that appear, in order, become 1..N (the finders scan in index order);
- MVCCIDs and trids: minus a base so the smallest is 1 (order and equality are kept);
- events that change nothing the model sees (a master store of the same value, a Tx of an unchanged
  descriptor, a keep_from move inside one archive) are dropped: each is a stutter of the model.
Writes the constants the trace cfg needs to consts.txt."""
import re, sys

raw, out, consts = sys.argv[1:4]
ev = []
for line in open(raw, errors="replace"):
    i = line.find("TLATRACE")
    if i < 0:
        continue
    f = dict(t.split("=", 1) for t in line[i + 8:].split())
    ev.append(f)
ev.sort(key=lambda f: int(f["seq"]))
boot = ev[0]
assert boot["a"] == "Boot", boot
ld0 = int(boot["ld"])
arch = []  # (model n, first page, last page)
for f in ev:
    if f["a"] == "Arch":
        arch.append((int(f["nx"]) - ld0, int(f["f"]), int(f["l"])))
# Arch nx is the new nxarv_num: the archive just made is nx-1
arch = [(n - 1, a, b) for (n, a, b) in arch]

def pg2arv(p):
    p = int(p)
    if p < 0:
        return 0
    for n, a, b in arch:
        if a <= p <= b:
            return n
    if arch and p < arch[0][1]:
        return arch[0][0]
    return (arch[-1][0] + 1) if arch else (int(boot["nx"]) - ld0)

idx = sorted({int(f["i"]) for f in ev if f["a"] == "Tx"} |
             {int(f["i"]) for f in ev if f["a"] in ("P4", "P5", "R1", "R3", "R4", "R5", "R5w", "Note", "Ab") and int(f["i"]) > 0})
imap = {r: k + 1 for k, r in enumerate(idx)}
mv = sorted({int(f[k]) for f in ev for k in ("o", "l", "m", "bm") if k in f and f["a"] in ("Tx", "P13", "P4", "MW12") and int(f[k]) > 0} |
            {int(f["r"]) for f in ev if f["a"] == "P13" and int(f["r"]) > 0})
mvbase = (mv[0] - 1) if mv else 0
def M(v):
    v = int(v)
    return 0 if v <= 0 else v - mvbase
tr = sorted({int(f["t"]) for f in ev if "t" in f and f["a"] in ("Tx", "P4", "P5", "R1", "R3", "R4", "Note", "Ab") and int(f["t"]) > 0} |
            {int(f["rt"]) for f in ev if f["a"] == "Note" and int(f["rt"]) > 0})
trbase = (tr[0] - 1) if tr else 0
def T(v):
    v = int(v)
    return 0 if v <= 0 else v - trbase
def C(v):
    v = int(v)
    return 0 if v < 0 else v
def I(v):
    v = int(v)
    return imap.get(v, 0)

outl = []
state = {"bB": 0, "bM": 0, "vf": None, "tx": {}, "cl": {}}
maxarv = 1
def emit(**kw):
    outl.append(kw)

for pos, f in enumerate(ev):
    a = f["a"]
    if a == "Boot" or a == "Delay" or a in ("P4f", "P5f"):
        continue
    if a == "Tx":
        i = I(f["i"])
        t = T(f["t"])
        st = int(f["st"])
        tup = (C(f["c"]) if t else 0, t, M(f["o"]) if t else 0, M(f["l"]) if t else 0, pg2arv(f["h"]) if t else 0,
               int(f["rep"]), st)
        # a loaddb worker: its client id is that of a session registered at another index
        w = 1 if tup[0] != 0 and any(j != i and c == tup[0] for j, c in state["cl"].items()) else 0
        state["cl"][i] = tup[0]
        tup = tup + (w,)
        if state["tx"].get(i) == tup:
            continue
        state["tx"][i] = tup
        emit(a="Tx", p=i, c=tup[0], t=tup[1], o=tup[2], l=tup[3], h=tup[4], rep=tup[5], st=tup[6], w=w)
    elif a == "Arch":
        n = int(f["nx"]) - ld0
        maxarv = max(maxarv, n)
        emit(a="Arch", p="log", cur=n)
    elif a == "Syscr":
        emit(a="Syscr", p="log", sc=int(f["sc"]) - ld0)
    elif a == "Vac":
        v = pg2arv(f["kf"])
        if state["vf"] == v:
            continue
        state["vf"] = v
        emit(a="Vac", p="vm", vf=v)
    elif a == "MW12":
        m = M(f["m"])
        b = pg2arv(f["p"])
        if state["bM"] == m and state["bB"] == b:
            continue
        state["bM"] = m
        state["bB"] = b
        emit(a="MW12", p="vm", m=m, b=b)
    elif a == "MW0":
        if state["bB"] == 0 and state["bM"] == 0:
            continue
        state["bB"] = 0
        state["bM"] = 0
        emit(a="MW0", p="vm")
    elif a == "P0":
        emit(a="P0", p="pur", vfp=pg2arv(f["kf"]))
    elif a == "P13":
        emit(a="P13", p="pur", rb=0 if int(f["b"]) < 0 else pg2arv(f["p"]), kp=pg2arv(f["kp"]), m=M(f["m"]),
             r=M(f["r"]))
    elif a == "P4":
        emit(a="P4", p="pur", bm=M(f["bm"]), i=I(f["i"]), t=T(f["t"]) if int(f["i"]) > 0 else 0)
    elif a == "P5":
        emit(a="P5", p="pur", i=I(f["i"]), t=T(f["t"]) if int(f["i"]) > 0 else 0,
             h=pg2arv(f["h"]) if int(f["i"]) > 0 else 0)
    elif a == "P6":
        if f.get("early") == "1":
            emit(a="P6", p="pur", early=1, cur=0, dl=0, s=0, u=0)
        else:
            emit(a="P6", p="pur", early=0, cur=int(f["nx"]) - ld0, dl=int(f["ld"]) + 1 - ld0, s=int(f["s"]), u=int(f["u"]))
    elif a == "R1":
        # log_abort_local sets TRAN_UNACTIVE_ABORTED before the undo and tla_tx logs it only at log_complete: an R1
        # that finds the transaction not abortable gets that later-logged state of the same trid just before it
        ri, rt = int(f["i"]), int(f["t"])
        cur_tx = state["tx"].get(I(ri))
        if f["found"] == "1" and f["ab"] == "0" and cur_tx is not None and cur_tx[6] == 1 and cur_tx[5] == 0:
            later = [g for g in ev[pos + 1:] if g["a"] == "Tx" and int(g["i"]) == ri and int(g["t"]) == rt and int(g["st"]) != 1]
            if later:
                tup = cur_tx[:6] + (int(later[0]["st"]),) + cur_tx[7:]
                state["tx"][I(ri)] = tup
                emit(a="Tx", p=I(ri), c=tup[0], t=tup[1], o=tup[2], l=tup[3], h=tup[4], rep=tup[5], st=tup[6], w=tup[7])
        emit(a="R1", p="pur", i=I(f["i"]), t=T(f["t"]), found=int(f["found"]), c=C(f["c"]), ab=int(f["ab"]))
    elif a == "Note":
        emit(a="Note", p="pur", i=I(f["i"]), k="s" if f["k"] == "0" else "u", t=T(f["t"]), n=int(f["n"]),
             rt=T(f["rt"]), rn=int(f["rn"]))
    elif a == "R3":
        emit(a="R3", p="pur", i=I(f["i"]), t=T(f["t"]), ok=int(f["ok"]))
    elif a == "R4":
        emit(a="R4", p="pur", i=I(f["i"]), t=T(f["t"]), c=C(f["c"]))
    elif a == "R5":
        emit(a="R5", p="pur", i=I(f["i"]), c=C(f["c"]), shut=int(f["shut"]))
    elif a == "R5w":
        emit(a="R5w", p="pur", i=I(f["i"]), c=C(f["c"]), ct=I(f["ct"]) if int(f["ct"]) >= 0 else 0)
    elif a == "Ab":
        emit(a="Ab", p="pur", i=I(f["i"]), t=T(f["t"]))
    elif a == "PEnd":
        emit(a="PEnd", p="pur")
    else:
        sys.exit("unknown event %r" % f)

with open(out, "w") as o:
    for k, e in enumerate(outl, 1):
        o.write("TLATRACE seq=%d " % k + " ".join("%s=%s" % (x, y) for x, y in e.items()) + "\n")
maxid = max([M(v) for v in mv] + [1]) + 1
maxtr = max([T(v) for v in tr] + [1]) + 1
maxcid = max([e.get("c", 0) for e in outl if e["a"] == "Tx"] + [1]) + 1
with open(consts, "w") as o:
    o.write("N=%d MaxArv=%d MaxId=%d MaxTr=%d MaxCid=%d events=%d indices=%s\n" %
            (len(idx), maxarv + 1, maxid, maxtr, maxcid, len(outl), idx))
print(open(consts).read().strip())
