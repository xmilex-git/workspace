#!/usr/bin/env python3
# usage: convert.py <raw TLATRACE file of one cub_server> [--before-stop] > <run>.log
#
# The events of the instrumented build (tools/fold-v2/harness/r716/instrumented.diff) as LogwrStop's actions, for
# tools/tla/trace2tla. L is the last session that entered xlogwr_get_log_pages (LEnter, by its thread index and
# transaction); L's events count from its LEnter, the stop's and the flushes' from the start of the log. Folded:
#   - StopRound1 carries shutL=1 when the round shut L's socket (L's thread index in shut=), else 0;
#   - between TailBegin and TailEnd (the stop's thread), the stop's first flush is StopTail and its flush end
#     StopTailDone (none: both at TailEnd); any other flush is FFlush and its end FEnd; a flush carries fetchL=1
#     when it made L's writer entry FETCH;
#   - the hangup watch of L's transaction: HFire (its poll saw the hangup), HIntr, HWake; the peer's own hangup is
#     not logged (the trace spec's hidden PHang);
#   - L's session teardown and sign-off (LEnd, LSignOff) end L; later events of its thread index are dropped;
#   - the run ends at StopFree (the server's own shutdown goes on after the manager is deleted), or with
#     --before-stop at the first MStop (a path test's teardown stops without the shutdown's tail flush).
import re
import sys

before_stop = "--before-stop" in sys.argv[2:]
ev = []
for line in open(sys.argv[1], errors="replace"):
    i = line.find("TLATRACE")
    if i < 0:
        continue
    f = dict(t.split("=", 1) for t in line[i + 8:].split() if "=" in t)
    ev.append(f)
ev.sort(key=lambda f: int(f["seq"]))

starts = [k for k, f in enumerate(ev) if f["a"] == "LEnter"]
if not starts:
    sys.exit("no LEnter in " + sys.argv[1])
k0 = starts[-1]
L = ev[k0]["p"]
TRAN = ev[k0]["tran"]

out = []
def emit(a, p, **kw):
    out.append("TLATRACE seq=%d a=%s p=%s%s" % (len(out), a, p, "".join(" %s=%s" % kv for kv in kw.items())))

l_done = False
shut_l = False
tail_main = None
tail_flushed = False
fetch_l = {}            # flusher thread -> its current flush fetched L
in_tail_flush = None    # the stop's thread while its tail flush runs
for k, f in enumerate(ev):
    a = f["a"]
    p = f.get("p", "")
    if k < k0 and a in ("LEnter", "LReg", "LSet", "LWait", "LWoken", "LCheck", "LSend", "LAwait", "LEnd",
                        "LSignOff", "HFire", "HIntr", "HWake"):
        continue    # another session's, before L
    if a in ("LEnter", "LReg", "LSet", "LWait", "LWoken", "LCheck", "LSend", "LAwait"):
        if p == L and not l_done:
            kw = {"out": f["out"]} if "out" in f else {}
            emit(a, "l", **kw)
    elif a == "LEnd":
        if p == L and not l_done:
            emit("LEnd", "l")
    elif a == "LSignOff":
        if p == L and not l_done:
            emit("LSignOff", "l")
            l_done = True
    elif a == "MStop":
        if before_stop:
            break
        emit("MStop", "m")
    elif a == "StopRound1":
        hit = (not l_done) and ("," + L + ",") in ("," + f["shut"].rstrip(",") + ",")
        shut_l = shut_l or hit
        emit("StopRound1", "m", shutL=1 if hit else 0)
    elif a in ("StopDrained1", "StopRound2", "StopFree"):
        emit(a, "m")
        if a == "StopFree":
            break
    elif a == "TailBegin":
        tail_main = p
    elif a == "TailEnd":
        if not tail_flushed:
            emit("StopTail", "m", fetchL=0)
            emit("StopTailDone", "m")
            tail_flushed = True
        tail_main = None
    elif a == "Fetch":
        if f["w"] == L and not l_done and k >= k0:    # an earlier session on the same thread entry is not L
            fetch_l[p] = 1
    elif a == "Flush":
        fl = fetch_l.pop(p, 0)
        if tail_main is not None and p == tail_main and not tail_flushed:
            emit("StopTail", "m", fetchL=fl)
            in_tail_flush = p if fl else None
            if not fl:
                emit("StopTailDone", "m")
            tail_flushed = True
        else:
            emit("FFlush", "f", fetchL=fl)
            fetch_l[p + "_end"] = fl
    elif a == "FlushEnd":
        if in_tail_flush is not None and p == in_tail_flush:
            emit("StopTailDone", "m")
            in_tail_flush = None
        elif fetch_l.pop(p + "_end", 0):
            emit("FEnd", "f")
    elif a == "HFire":
        if f["tran"] == TRAN and not l_done:
            emit("HFire", "h")
    elif a in ("HIntr", "HWake"):
        if f["tran"] == TRAN and not l_done:
            emit(a, "h")
print("\n".join(out))
