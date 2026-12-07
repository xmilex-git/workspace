#!/usr/bin/env python3
"""convert.py -- TLATRACE logs of docs/tla/CBRD-27430-remote/traces into MasterAdoptTraceData.tla and the trace
cfgs. Connections are numbered by the first appearance of their peer port, descriptor numbers by first
appearance; a session's events are found by the token its Commit named."""
import pathlib

D = pathlib.Path("/home/cubrid/dev/workspace/docs/tla/CBRD-27430-remote")
T = D / "traces"

def parse(path):
    ev = []
    for line in path.read_text().splitlines():
        if not line.startswith("TLATRACE "):
            continue
        p = line.split()
        ev.append((int(p[1]), p[2], {k: int(v) for k, v in (t.split("=", 1) for t in p[3:])}))
    ev.sort(key=lambda e: e[0])
    return ev

def convert(path):
    raw = parse(path)
    conn, fds, tok, sent = {}, {}, {}, set()
    cid = lambda port: conn.setdefault(port, len(conn) + 1)
    out, first_up, closed = [], True, False
    for n, (ts, a, kv) in enumerate(raw):
        if a == "LinkUp":
            if first_up:
                first_up = False        # the registration at startup: the model starts with the link up
            else:
                out.append({"a": "LinkUp"})
        elif a == "LinkDown":
            if not closed:              # after ProcClose the model's link is already down
                out.append({"a": "LinkDown"})
        elif a == "ProcClose":
            closed = True
            out.append({"a": a})
        elif a in ("ToolConnect", "MasterTransfer"):
            if a == "MasterTransfer":
                sent.add(kv["port"])
            out.append({"a": a, "c": cid(kv["port"])})
        elif a == "MasterDone":
            out.append({"a": "MasterFree" if kv["port"] in sent else "MasterReject", "c": cid(kv["port"])})
        elif a == "RecvInsert":
            refused = any(b == "RecvRefuse" and k["port"] == kv["port"] for _, b, k in raw[n + 1:n + 3])
            if not refused:
                out.append({"a": a, "c": cid(kv["port"]), "f": fds.setdefault(kv["fd"], len(fds) + 1)})
        elif a == "RecvRefuse":
            out.append({"a": a, "c": cid(kv["port"]), "f": fds.setdefault(kv["fd"], len(fds) + 1)})
        elif a in ("ChanEnd", "ChanExit", "Prep", "AbortPrep"):
            out.append({"a": a, "c": cid(kv["port"])})
        elif a == "Commit":
            tok[kv["token"]] = cid(kv["port"])
            out.append({"a": a, "c": cid(kv["port"])})
        elif a in ("SessUnregister", "SessSignOff", "SessClose"):
            if kv["token"] in tok:      # a session of the local socket is not in the model
                out.append({"a": a, "c": tok[kv["token"]]})
                if a == "SessClose":
                    del tok[kv["token"]]
        else:
            out.append({"a": a})
    # cub_master stamps MasterTransfer after sendmsg returned; the server may stamp its receive first
    for k, e in enumerate(out):
        if e["a"] in ("RecvInsert", "RecvRefuse") and not any(
                x["a"] == "MasterTransfer" and x["c"] == e["c"] for x in out[:k]):
            j = next(n for n, x in enumerate(out) if x["a"] == "MasterTransfer" and x["c"] == e["c"])
            out.insert(k, out.pop(j))
    return out, len(conn), len(fds)

def tla(name, events):
    rows = []
    for e in events:
        f = ['a |-> "%s"' % e["a"]]
        f.append("c |-> %d" % e.get("c", 0))
        f.append("f |-> %d" % e.get("f", 0))
        rows.append("  [" + ", ".join(f) + "]")
    return name + " == <<\n" + ",\n".join(rows) + "\n>>\n"

def cfg(name, log, nc, nf, accept):
    head = ("\\* expect: violation TraceNotDone\n\\* deadlock-off: a recorded run is finite\n" if accept else
            "\\* expect: pass\n\\* deadlock-off: a tampered run stops where the model refuses it\n")
    (D / name).write_text(head + "SPECIFICATION TSpec\nCONSTANTS NC = %d  NF = %d  Mutant = \"none\"\n"
                          "CONSTANT TraceLog <- %s\nINVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n" % (nc, nf, log))

body = ["----------------------- MODULE MasterAdoptTraceData ------------------------",
        "(* Recorded from the instrumented optdebug build of cas-fold-v2 (MAP.md, Trace validation);",
        "   made by tools/fold-v2/harness/r682/tla/convert.py from traces/*.log. *)", ""]
runs = {}
for run, op in (("lifecycle", "RunLifecycle"), ("abort", "RunAbort"), ("master", "RunMaster"), ("refuse", "RunRefuse")):
    ev, nc, nf = convert(T / (run + ".log"))
    runs[run] = (ev, nc, nf)
    body.append(tla(op, ev))
    cfg("MasterAdoptTrace.witness-trace-%s.cfg" % run, op, max(nc, 1), max(nf, 1), True)
    print(run, len(ev), "events", nc, "connections", nf, "descriptor numbers", sorted({e["a"] for e in ev}))

# tampered runs of lifecycle: the session closes before it leaves the registry; a session appears after the
# stop walked the registry
ev, nc, nf = runs["lifecycle"]
bad = list(ev)
i = next(k for k, e in enumerate(bad) if e["a"] == "SessUnregister")
j = next(k for k, e in enumerate(bad) if e["a"] == "SessClose" and e["c"] == bad[i]["c"])
bad[i], bad[j] = bad[j], bad[i]
body.append(tla("BadCloseBeforeUnreg", bad))
cfg("MasterAdoptTrace.reject-close-before-unreg.cfg", "BadCloseBeforeUnreg", nc, nf, False)
bad = list(ev)
k = max(n for n, e in enumerate(bad) if e["a"] == "Commit")
c = bad.pop(k)
w = next(n for n, e in enumerate(bad) if e["a"] == "StopWaitReg")
bad.insert(w + 1, c)
body.append(tla("BadLateCommit", bad))
cfg("MasterAdoptTrace.reject-late-commit.cfg", "BadLateCommit", nc, nf, False)
body.append("=" * 77)
(D / "MasterAdoptTraceData.tla").write_text("\n".join(body) + "\n")
