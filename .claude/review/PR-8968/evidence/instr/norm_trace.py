#!/usr/bin/env python3
"""Turn a raw TLATRACE log of the instrumented PR 8968 build into PxCloneSource events.

Roles: M = the thread whose SetInfo names the scenario query (sha= given, or the first SetInfo
whose query has workers); w1..wn = the tasks M pushed, in push order (a worker thread is mapped
to its task by its first clone event); R = any other thread touching E1/E2 (recompile, execute);
D = the thread of Mark events. Entries: E1 = the entry M fixes (or the first entry of the sha),
E2 = the entry R inserts. Only events of these roles and entries are kept, from M's Fix (cached)
or SetInfo (one-shot) on. usage: norm_trace.py <raw.log> [sha8] > <events.log>"""
import re, sys

raw = [l for l in open(sys.argv[1], errors="replace") if "TLATRACE" in l]
want_sha = sys.argv[2] if len(sys.argv) > 2 else None
ev = []
for l in raw:
    f = dict(t.split("=", 1) for t in l[l.index("TLATRACE") + 8:].split() if "=" in t)
    f["seq"] = int(f["seq"])
    ev.append(f)
ev.sort(key=lambda f: f["seq"])

# the main thread: the SetInfo of the scenario query that is followed by a Push on the same thread
main = None
for i, f in enumerate(ev):
    if f["a"] == "SetInfo" and (want_sha is None or f["sha"] == want_sha):
        if any(g["a"] == "Push" and g["thr"] == f["thr"] for g in ev[i + 1:i + 400]):
            main, si = f["thr"], i
            break
assert main is not None, "no SetInfo with pushes"
setinfo = ev[si]
cached = setinfo["xent"] not in ("(nil)", "0", "0x0")
# start: M's Fix right before its SetInfo (cached) or the SetInfo (one-shot)
start = si
if cached:
    for j in range(si - 1, -1, -1):
        if ev[j]["thr"] == main and ev[j]["a"] == "Fix" and ev[j]["ent"] == setinfo["xent"]:
            start = j
            break
    assert start != si, "no Fix of the main entry before SetInfo"
# end: M's last event of this query (Free for one-shot, Unfix of the entry for cached)
end = None
for j in range(si + 1, len(ev)):
    g = ev[j]
    if g["thr"] != main:
        continue
    if not cached and g["a"] == "Free":
        end = j
        break
    if cached and g["a"] == "Unfix" and g["ent"] == setinfo["xent"]:
        end = j
        break
if end is None:
    end = len(ev) - 1   # the run stopped inside the query (a crash): keep every event
win = ev[start:]
sha = setinfo["sha"] if cached else None
ents = {}
if cached:
    ents[setinfo["xent"]] = "E1"
# tasks in push order
tasks = {}
for g in ev[si:end + 1]:
    if g["thr"] == main and g["a"] == "Push":
        tasks[g["task"]] = "w%d" % (len(tasks) + 1)
thr2w = {}
for g in win:
    if g["seq"] <= ev[end]["seq"] and g["a"] != "Push" and "task" in g and g["task"] in tasks:
        assert thr2w.get(g["thr"], tasks[g["task"]]) == tasks[g["task"]], "a thread ran two tasks"
        thr2w[g["thr"]] = tasks[g["task"]]
out = []
for g in win:
    a, thr = g["a"], g["thr"]
    if g["seq"] > ev[end]["seq"] and a not in ("Unfix", "Fix", "Mark", "TBR", "Insert", "Recompiled"):
        continue
    if (thr in thr2w or thr == main) and g["seq"] > ev[end]["seq"]:
        continue
    if a == "Insert" and g.get("ins") == "1" and (sha is None or g["sha"] == sha):
        ents.setdefault(g["ent"], "E2")
    e = ents.get(g.get("ent"))
    rec = None
    if thr == main and g["seq"] <= ev[end]["seq"]:
        if a in ("Fix", "Unfix") and e:
            rec = dict(a=a, p="M", ent=e, **({"del": g["del"]} if a == "Unfix" else {}))
        elif a == "SetInfo":
            rec = dict(a=a, p="M", info="none" if cached else "I")
        elif a == "Push":
            rec = dict(a=a, p="M", w=tasks[g["task"]])
        elif a in ("Swap", "Restore", "PFree", "Join", "Null", "Free"):
            rec = dict(a=a, p="M")
    elif thr in thr2w:
        w = thr2w[thr]
        if a in ("WFix", "Fix") and e:
            # head: the CAS of xcache_clone_fixed_entry (); develop: the worker's own lookup fix
            rec = dict(a="WFix", p=w, ent=e)
        elif a == "WRead":
            info = g["info"]
            rec = dict(a=a, p=w, info="I" if info == setinfo["info"] else ("none" if info in ("(nil)", "0x0") else "P"))
        elif a in ("WClone", "WCloneOne"):
            rec = dict(a=a, p=w, err=int(g["err"]))
        elif a == "Unfix" and e:
            rec = dict(a=a, p=w, ent=e, **{"del": g["del"]})
        elif a == "Pop":
            rec = dict(a=a, p=w)
    elif a == "Mark" and e:
        rec = dict(a=a, p="D", ent=e, **{"del": g["del"]})
    elif e and a in ("Fix", "Unfix", "TBR", "Insert", "Recompiled"):
        if a == "Insert" and g.get("ins") != "1":
            continue
        rec = dict(a=a, p="R", ent=e, **({"del": g["del"]} if a == "Unfix" else {}))
    if rec is not None:
        rec["seq"] = g["seq"]
        out.append(rec)
for n, r in enumerate(out, 1):
    fields = " ".join("%s=%s" % (k, v) for k, v in r.items() if k not in ("seq", "a", "p"))
    print(("TLATRACE seq=%d a=%s p=%s %s" % (n, r["a"], r["p"], fields)).rstrip())
