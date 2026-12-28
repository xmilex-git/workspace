#!/usr/bin/env python3
# Python: folds and renames the events of a uprobe recording (state per context), which bash cannot hold.
# usage: convert.py <raw.txt> <root hex|auto> <pair|auto> <first> <max events> [tran] > <run>.log
# tran: the transaction index whose Abort events belong to the contexts (a run with one such session).
# The raw file is the output of slots.bt on the PR's gha-ci optdebug build. The model has one slot pair: the
# contexts of the chosen pair are kept, a cache fill by a context of another pair becomes XLoad.
import collections, sys
raw, root, want, first, limit = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
tran = sys.argv[6] if len(sys.argv) > 6 else None
ev = []
for line in open(raw):
    t = line.split()
    if len(t) < 3 or not t[0].isdigit():
        continue
    ev.append((int(t[0]), int(t[1]), t[2], dict(x.split("=") for x in t[3:])))
ev.sort(key=lambda x: x[0])
if root == "auto":
    root = collections.Counter(f["root"] for _, _, a, f in ev if a == "Lookup" and f["e"] != "0").most_common(1)[0][0]
# episodes of a context: from the first Lookup to the successful Put or the Free
epi, cur, n = {}, {}, 0
eproot, eppair, epown = {}, {}, set()
entry_of = {}
for i, (ts, tid, a, f) in enumerate(ev):
    if "ctx" not in f:
        continue
    k = (tid, f["ctx"])
    if a == "Lookup" and (k not in cur or k in entry_of):
        n += 1; cur[k] = n; eproot[n] = f["root"]; entry_of.pop(k, None)
    if k not in cur:
        continue
    epi[i] = cur[k]
    if a == "Lookup" and f["e"] != "0":
        entry_of[k] = f["e"]
    if a == "Lock" and f["lk"] == "2":  # NULL_LOCK: unpacks for itself and leaves the slots alone
        epown.add(cur[k]); del cur[k]; entry_of.pop(k, None)
    if a == "Take":
        eppair[cur[k]] = (int(f["slots"], 16) - int(entry_of[k], 16) - 0x20) // 16
    if (a == "Put" and f["old"] == "0") or a == "Free":
        del cur[k]; entry_of.pop(k, None)
cnt = collections.Counter(eppair[e] for e in eppair if eproot[e] == root)
pair = cnt.most_common(1)[0][0] if want == "auto" else int(want)
print("# root %s, slot pair %d, contexts per pair %s" % (root, pair, dict(cnt)))
ids = {"0": 0}
def oid(p):
    return ids.setdefault(p, len(ids))
held = []
free, name, out, rem = ["s%d" % i for i in range(1, 30)], {}, [], {}
def emit(a, p, **kw):
    out.append("TLATRACE seq=%d a=%s p=%s%s" % (len(out) + 1, a, p, "".join(" %s=%s" % x for x in kw.items())))
for i, (ts, tid, a, f) in enumerate(ev):
    if a == "Rem":
        rem[tid] = f["root"] == root
        if rem[tid]:
            emit("Rem", "d")
        continue
    if a == "FSlot":
        if rem.get(tid):
            rem.setdefault((tid, "n"), 0)
            s = rem[(tid, "n")]; rem[(tid, "n")] += 1
            if s // 2 == pair:
                emit("F%d" % (s % 2 + 1), "d", pred=oid(f["pred"]))
        continue
    if a == "Abort":
        if f["tran"] == tran:   # the contexts that hold an expression now
            for p in held:
                emit("Abort", p)
        continue
    if a == "Out":
        if rem.pop(tid, False):
            emit("Out", "d")
        rem.pop((tid, "n"), None)
        continue
    e = epi.get(i)
    if e is None or eproot[e] != root:
        continue
    if e in epown:
        if a == "Load" and f["won"] == "1":
            emit("XLoad", "x")
        if a == "Lookup" and f["e"] != "0":
            name[e] = free.pop(0); emit("Lookup", name[e], hit=1, lk=0)
        if a == "Lock":
            emit("Own", name[e]); free.insert(0, name[e])
        continue
    if eppair.get(e) != pair:
        if a == "Load" and f["won"] == "1":
            emit("XLoad", "x")
        continue
    if e not in name:
        name[e] = free.pop(0)
    p = name[e]
    if a == "Lookup":
        emit("Lookup", p, hit=int(f["e"] != "0"), lk=1)
    elif a == "Load":
        emit("Load", p, won=f["won"])
    elif a == "Take":
        emit("Take%d" % (int(f["i"], 16) + 1), p, pred=oid(f["pred"]))
    elif a == "Unpack":
        emit("Unpack", p, pred=oid(f["pred"]))
    elif a in ("Held", "Gone"):
        emit(a, p, pred=oid(f["pred"])); held.remove(p) if p in held else None
    elif a == "Clear":
        emit("Clear", p, pred=oid(f["pred"]))
    elif a == "Put":
        emit("Put%d" % (int(f["i"], 16) + 1), p, pred=oid(f["pred"]), ok=int(f["old"] == "0"))
    elif a == "Free":
        emit("Free", p, pred=oid(f["pred"]))
    if (a == "Take" and f["pred"] != "0") or a == "Unpack":
        held.append(p)
    if (a == "Put" and f["old"] == "0") or a == "Free":
        free.insert(0, p)
# known cache state: start after the first DDL that removed the entry
roots = [(a, f) for _, _, a, f in ev if a == "Lookup" and f["root"] == root]
fresh = roots[0][1]["e"] == "0"    # the class was new: its first lookup found no entry
start = 0 if fresh else next(i for i, l in enumerate(out) if " a=Out " in l) + 1
out = ["TLATRACE seq=%d %s" % (i + 1, l.split(" ", 2)[2]) for i, l in enumerate(out[start:])]
print("\n".join(out[first:first + limit]))
print("# %d of %d events, names %s" % (min(limit, len(out) - first), len(out), sorted(set(name.values()))))
