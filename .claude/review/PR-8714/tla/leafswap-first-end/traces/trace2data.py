#!/usr/bin/env python3
"""trace2data.py <run1-direct.log> <run2-split.log> <Module>
Generates OvfDirChainTraceData.tla from two real recorded runs of PR 8714 head f1aa700021:
  - Direct*:  Run 1 (h2_repro: Swap -> CrashAfterSwap -> FindLeftover on page 1 -> KeyDump matches)
  - Split*:   Run 2 (Swap -> CrashAfterSwap -> 1,112 AppendOvf + 4 Splits (3 with keep_last=1) ->
                     FindLeftover on page 1 -> KeyDump matches all 3,030 overflow objects across 7 pages).
              Consecutive AppendOvf events between structural steps (Split / FindLeftover) are grouped
              into AppendBatch entries so TLC checks every logged (o, page) deterministically in order
              without formatting a 65 MB 1,119-state counterexample dump.
  - Reject*:  corrupted variants (wrong page, missing crash) to verify the trace spec refuses invalid runs.
"""
import sys

def toks(line):
    i = line.find("TLATRACE")
    return dict(t.partition("=")[::2] for t in line[i + 8:].split()) if i >= 0 else None

def oid(s):
    v, p, sl = s.split("|")
    return (int(v), int(p), int(sl))

def vpid(s):
    v, p = s.split("|")
    return (int(v), int(p))

def parse_run(path, batch_appends=False):
    ev = [t for t in (toks(l) for l in open(path)) if t]
    dumps, cur = [], None
    for i, t in enumerate(ev):
        if t["a"] == "KeyDump":
            if t["part"] == "leaf":
                cur = {"i": i, "leaf": [oid(x) for x in t["oids"].split(",") if x], "pages": [], "dir": []}
            elif t["part"] == "page":
                cur["pages"].append((vpid(t["page"]), [oid(x) for x in t["oids"].split(",") if x]))
            elif t["part"] == "dir":
                cur["dir"].append([(oid(e.split("@")[0]), vpid(e.split("@")[1])) for e in t["ents"].split(",") if e])
            elif t["part"] == "end":
                dumps.append(cur)
    si = next(i for i, t in enumerate(ev) if t["a"] == "Swap")
    swap = ev[si]
    before = [d for d in dumps if d["i"] < si and vpid(swap["page"]) in [p for p, _ in d["pages"]]][-1]
    li = next(i for i, t in enumerate(ev[si:], si) if t["a"] == "FindLeftover")
    after = next(d for d in dumps if d["i"] > li)

    pgs = {p: k + 1 for k, (p, _) in enumerate(before["pages"])}
    next_pg = len(pgs) + 1
    for t in ev[si:li + 1]:
        if t["a"] == "Split":
            np = vpid(t["new"])
            if np not in pgs:
                pgs[np] = next_pg
                next_pg += 1

    allo = set(before["leaf"]) | {o for _, os in before["pages"] for o in os}
    allo |= {s for dp in before["dir"] for s, _ in dp}
    allo |= {o for _, os in after["pages"] for o in os}
    for t in ev[si:li + 1]:
        a = t["a"]
        if a == "Swap":
            allo.add(oid(t["moved"]))
            allo.add(oid(t["deleted"]))
        elif a == "AppendOvf":
            allo.add(oid(t["o"]))
        elif a == "Split":
            allo.add(oid(t["sep"]))
            allo.add(oid(t["last"]))
            allo.add(oid(t["ins"]))
        elif a == "FindLeftover":
            allo.add(oid(t["o"]))

    rank = {o: k + 1 for k, o in enumerate(sorted(allo))}
    recs = []
    pending_appends = []

    def flush_appends():
        if not pending_appends:
            return
        if batch_appends:
            CHUNK = 30
            for k in range(0, len(pending_appends), CHUNK):
                chunk = pending_appends[k:k + CHUNK]
                items = ", ".join("[o |-> %d, page |-> %d]" % (o, p) for o, p in chunk)
                recs.append('[a |-> "AppendBatch", items |-> <<%s>>]' % items)
        else:
            for o, p in pending_appends:
                recs.append('[a |-> "AppendOvf", o |-> %d, page |-> %d]' % (o, p))
        pending_appends.clear()

    for i, t in enumerate(ev[si:li + 1], si):
        a = t["a"]
        if a == "AppendOvf":
            p = vpid(t["page"])
            if p in pgs:
                pending_appends.append((rank[oid(t["o"])], pgs[p]))
        else:
            flush_appends()
            if a == "Swap" and i == si:
                recs.append('[a |-> "Swap", moved |-> %d, deleted |-> %d, page |-> %d]' % (
                    rank[oid(t["moved"])], rank[oid(t["deleted"])], pgs[vpid(t["page"])]))
            elif a == "CrashAfterSwap":
                recs.append('[a |-> "CrashAfterSwap"]')
            elif a == "Split":
                recs.append('[a |-> "Split", target |-> %d, new |-> %d, keep_last |-> %s, grow_right |-> %s, sep |-> %d, last |-> %d, ins |-> %d, to_low |-> %s]' % (
                    pgs[vpid(t["target"])], pgs[vpid(t["new"])],
                    "TRUE" if t["keep_last"] == "1" else "FALSE",
                    "TRUE" if t["grow_right"] == "1" else "FALSE",
                    rank[oid(t["sep"])], rank[oid(t["last"])], rank[oid(t["ins"])],
                    "TRUE" if t["to_low"] == "1" else "FALSE"))
            elif a == "FindLeftover" and i == li:
                recs.append('[a |-> "FindLeftover", o |-> %d, page |-> %d, found |-> %s]' % (
                    rank[oid(t["o"])], pgs[vpid(t["page"])], "TRUE" if t["found"] == "1" else "FALSE"))
    flush_appends()
    return before, after, pgs, rank, recs

def emit(prefix, before, after, pgs, rank, recs):
    O = lambda o: "<<%d, 1>>" % rank[o]
    lines = []
    lines.append("%sNOid == %d" % (prefix, len(rank)))
    lines.append("%sMaxPg == %d" % (prefix, len(pgs) + 2))
    lines.append("%sPageCap == %d" % (prefix, max(len(os) for _, os in before["pages"] + after["pages"])))
    lines.append("%sLeaf == {%s}" % (prefix, ", ".join(O(o) for o in before["leaf"])))
    lines.append("%sChain == <<%s>>" % (prefix, ", ".join(str(pgs[p]) for p, _ in before["pages"])))
    lines.append("%sPages == <<%s>>" % (prefix, ",\n  ".join("<<%s>>" % ", ".join(O(o) for o in os) for _, os in before["pages"])))
    lines.append("%sDir == <<%s>>" % (prefix, ", ".join("<<%s>>" % ", ".join("[sep |-> %d, pg |-> %d]" % (rank[s], pgs[p]) for s, p in dp) for dp in before["dir"])))
    lines.append("%sChainAfter == <<%s>>" % (prefix, ", ".join(str(pgs[p]) for p, _ in after["pages"])))
    lines.append("%sFlatAfter == <<%s>>" % (prefix, ", ".join(O(o) for _, os in after["pages"] for o in os)))
    lines.append("%sTrace == <<\n  %s\n>>" % (prefix, ",\n  ".join(recs)))
    return "\n".join(lines)

r1 = parse_run(sys.argv[1], batch_appends=False)
r2 = parse_run(sys.argv[2], batch_appends=True)
mod = sys.argv[3]

print("---- MODULE %s ----" % mod)
print("\\* Generated by traces/trace2data.py from real PR 8714 head (f1aa700021) instrumented runs")
print("EXTENDS Naturals, Sequences")
print("")
print(emit("Direct", *r1))
print("")
print(emit("Split", *r2))
print("")
bad_page = list(r1[4])
bad_page[-1] = bad_page[-1].replace("page |-> 1", "page |-> 2")
print("RejectWrongPageTrace == <<\n  %s\n>>" % ",\n  ".join(bad_page))
no_crash = [r for r in r1[4] if '"CrashAfterSwap"' not in r]
print("RejectNoCrashTrace == <<\n  %s\n>>" % ",\n  ".join(no_crash))
print("====")
sys.stderr.write("Run1: objects=%d pages=%d->%d steps=%d\n" % (len(r1[3]), len(r1[0]["pages"]), len(r1[1]["pages"]), len(r1[4])))
sys.stderr.write("Run2: objects=%d pages=%d->%d steps=%d\n" % (len(r2[3]), len(r2[0]["pages"]), len(r2[1]["pages"]), len(r2[4])))
