#!/usr/bin/env python3
# convert.py (Python: folds one thread's raw TLATRACE events into PeekReprFetch steps, with per-run state): RAW OUT
# RAW: the instrumented server's event file of one run; OUT: the model events (TLATRACE a=... p=s), for trace2tla.
# Prints the run's constants for the trace cfg and the C6 check (the class's representation cache fix count after the
# execution).
import re
import sys


def parse(path):
    evs = []
    on = False
    for line in open(path, errors="replace"):
        if line.startswith("MARK warm-done"):
            on = True
            continue
        if line.startswith("MARK a-done"):
            break
        if not on or "TLATRACE" not in line:
            continue
        f = {}
        for tok in line[line.index("TLATRACE") + 8:].split():
            k, _, v = tok.partition("=")
            f[k] = v
        evs.append(f)
    return evs


def main():
    raw, out = sys.argv[1], sys.argv[2]
    evs = parse(raw)
    opens = [i for i, e in enumerate(evs) if e["a"] == "Open" and e.get("name") == "dba.t"]
    if not opens:
        sys.exit("no scan of dba.t")
    i0 = opens[0]
    th, cls = evs[i0]["p"], evs[i0]["cls"]
    caches = {evs[i0]["pred"]: "pred", evs[i0]["rest"]: "rest"}
    # the scan's events: its thread, from its Open to the thread's next Open; PlanFree of the class
    scan = []
    for e in evs[i0 + 1:]:
        if e["p"] != th:
            continue
        if e["a"] == "Open":
            break
        scan.append(e)
    # the data page: the one the scan peeks or collects from
    page = next(e["vpid"] for e in scan if e["a"] in ("RPeek", "BCollect"))
    # representations: the last one is L, older ones A, B, ... (newest first)
    last = max(int(e["last"]) for e in scan if e["a"] == "RdHdr" and "last" in e) if any(
        e["a"] == "RdHdr" for e in scan) else None
    repids = set()
    for e in scan:
        if e["a"] == "RdHdr" and e.get("cache") in caches:
            repids.add(int(e["repid"]))
        if e["a"] == "BCollect" and int(e["unknown"]) > 0:
            repids.add(int(e["unknown"]))
        if e["a"] == "BLearn":
            repids.add(int(e["repid"]))
    if last is None:
        last = max(repids)
    repids.add(last)
    names = {}
    for n, rid in enumerate(sorted(repids, reverse=True)):
        names[rid] = "L" if rid == last else "ABCDEFG"[n - 1]
    # rows: the page's slots, in order
    slots = sorted({int(e["slot"]) for e in scan if e["a"] in ("RPeek", "BEmit", "RdStart") and "slot" in e})
    row = {s: k + 1 for k, s in enumerate(slots)}
    reprs = {}
    frame_ix, lsa_ix, last_frame, last_lsa = 0, 0, None, None

    def fl(e):
        nonlocal frame_ix, lsa_ix, last_frame, last_lsa
        if last_frame is not None and e["frame"] != last_frame:
            frame_ix += 1
        if last_lsa is not None and e["lsa"] != last_lsa:
            lsa_ix += 1
        last_frame, last_lsa = e["frame"], e["lsa"]
        return frame_ix, lsa_ix

    outl = []
    aborted = False
    in_learn = False      # a BCollect of nothing before an unknown representation, the learn not ended yet
    learn_letgo = False
    learn_refix = None
    rd_slot = None
    path = None
    eval_reads = False
    proj_reads = False
    phase = None          # batch: "chunk" (collected, before BPost), "proj" (after BPost)
    pins = None

    def emit(a, **kv):
        outl.append("TLATRACE a=%s p=s %s" % (a, " ".join("%s=%s" % (k, v) for k, v in kv.items())))

    def abort():
        nonlocal aborted
        if not aborted:
            aborted = True
            emit("Abort")

    for e in scan:
        a = e["a"]
        if aborted and a not in ("PlanFree",):
            continue
        if a == "RPeek":
            if e["vpid"] != page:
                continue
            path = path or "row"
            f, l = fl(e)
            emit("RPeek", row=row[int(e["slot"])], mode=e["mode"], f=f, l=l)
        elif a == "RdStart":
            if e["cache"] not in caches:
                continue
            rd_slot = int(e["slot"])
            if phase == "chunk":
                eval_reads = True
            if phase == "proj":
                proj_reads = True
            emit("RdStart", c=caches[e["cache"]])
        elif a == "RdHdr":
            if e["cache"] not in caches:
                continue
            nm = names[int(e["repid"])]
            if rd_slot is not None:
                reprs[row[rd_slot]] = nm
            emit("RdHdr", repr=nm, fetch=e["fetch"], hit=e.get("hit", "0"), pcopy=e["pcopy"])
        elif a == "RdFetchDone":
            if e["cache"] not in caches:
                continue
            if e["ok"] != "1":
                abort()
            elif e["letgo"] == "0":
                emit("RdFetchHeld")
        elif a == "LetGo":
            if e["vpid"] != page:
                continue
            fl(e)
            if in_learn:
                learn_letgo = True
            emit("LetGo")
        elif a == "Refix":
            if e["vpid"] != page:
                continue
            f, l = fl(e)
            if in_learn:
                learn_refix = (f, l)
            else:
                emit("Refix", f=f, l=l)
        elif a == "RefixFail":
            abort()
        elif a == "RdVal":
            if e["cache"] not in caches:
                continue
            emit("RdVal", src=e["src"])
        elif a == "RChk1":
            kv = {"restart": e["restart"]}
            emit("RChk1", **kv)
        elif a == "RChk2":
            emit("RChk2", restart=e["restart"])
        elif a == "ROut":
            emit("ROut")
        elif a == "BCollect":
            path = path or "batch"
            n = int(e["n"])
            if n == 0 and int(e["unknown"]) > 0:
                in_learn, learn_letgo, learn_refix = True, False, None
                reprs[row.get(int(e["slot"]) + 1, int(e["slot"]) + 1)] = names[int(e["unknown"])]
            else:
                phase = "chunk"
            emit("BCollect", n=n)
        elif a == "BLearn":
            if e["err"] != "0" and e["ok"] != "1":
                abort()
                continue
            acc = e["ok"]
            if learn_letgo:
                if learn_refix is None:
                    abort()
                    continue
                emit("BLearnRefix", f=learn_refix[0], l=learn_refix[1], acc=acc)
            else:
                emit("BLearnHeld", acc=acc)
            in_learn = False
        elif a == "BPost":
            phase = "proj"
            emit("BPost", fb=e["unfixed"])
        elif a == "BEmit":
            emit("BEmit", row=row[int(e["slot"])])
        elif a == "ScanErr":
            abort()
        elif a == "PlanFree":
            pins = int(e["pins"])
            emit("Cleanup", pins=pins)
        elif a == "PinEnd":
            break
    open(out, "w").write("\n".join(outl) + "\n")
    # every row's representation: rows not read through a cache are in the batch's chunks, whose representations
    # the plan decodes; the setup leaves L for rows 1-4 (two representations) or 1-2 (three)
    n = len(slots) if slots else 6
    rr = [reprs.get(k) for k in range(1, n + 1)]
    # C6: the class's representation cache entry, its fix count after the execution (any thread)
    fc = [e for e in evs[i0:] if e["a"] == "Fcnt" and e.get("cls") == cls]
    fcnt_last = fc[-1]["n"] if fc else "none"
    fcnt_max = max(int(e["n"]) for e in fc) if fc else 0
    maxenv = frame_ix + lsa_ix
    print("path=%s N=%d repr=%s evalreads=%s projreads=%s maxenv=%d frames=%d lsas=%d pins_at_cleanup=%s "
          "aborted=%s events=%d fcnt_last=%s fcnt_max=%d" % (path, n, ",".join(x or "?" for x in rr), eval_reads,
                                                            proj_reads, maxenv, frame_ix, lsa_ix, pins, aborted,
                                                            len(outl), fcnt_last, fcnt_max))


main()
