# events.py <raw> <out>: the HaNotice events of one recorded run (r680/instrument.py, trace/R680Trace.java), as
# "TLATRACE seq=<n> a=<Action> p=<c1|c2|-> <field>=<0|1>" lines for tools/tla/trace2tla. stderr: MaxW=<n> MaxGen=<n>.
# - the trace starts at the first session event of c1 (its first EndReq): the setup (the first channel's HELLO, its
#   ADMISSION's take, ack and receipt; both connections' park and admission) is the model's Init
# - the clients are the first two ports a session is admitted for (c1, c2); after a "Mark what=reconnect c=<k>" the
#   next Park is c<k>'s, and an Admit of that Park's port gives c<k> its new port
# - a BeginReq refused (ok=0) followed by the Close of its port is the model's Close (the woken thread's own CAS); a
#   BeginReq taken is followed by an EndTran made from the session's next event: EndReq (reset=0) or a Close with
#   yielded=0 (reset=1, the boundary reset)
# - after a ChanDown, the next Take and Ack (the new channel's HELLO ADMISSION) are one ChanUp
# - the trace ends at "Mark what=end"
import re, sys
RW = 1
raw, out = sys.argv[1], sys.argv[2]
ev = []
for k, line in enumerate(open(raw)):
    m = re.match(r"TLATRACE (\d+) (\d+) (\w+)(.*)$", line.strip())
    if m:
        ev.append((int(m.group(1)), k, m.group(3), dict(re.findall(r"(\w+)=(\S+)", m.group(4)))))
ev.sort()
port_of, client_of = {}, {}
started = False
pending_reconnect = None
park_port = {}
init_parked = set()
busy = set()
refused_begin = {}
after_down = None
res, writes, downs = [], 0, 0
def emit(a, p="-", **f):
    res.append((a, p, f))
def st(mask):
    return 1 if int(mask) & RW else 0
for ns, _, a, f in ev:
    if a == "Mark" and f.get("what") == "end":
        break
    if a == "Mark" and f.get("what") == "reconnect":
        pending_reconnect = "c" + f["c"]
        continue
    port = int(f["port"]) if "port" in f else None
    if a == "Admit":
        c = park_port.pop(port, None)
        if c is None:
            if port in init_parked and len(port_of) < 2:
                init_parked.discard(port)
                c = "c%d" % (len(port_of) + 1)   # a first connection: the model's Init
                port_of[c] = port
                client_of[port] = c
            continue                             # not a broker's driver (cubrid changemode)
        if f["ok"] == "1":
            port_of[c] = port
            client_of[port] = c
        emit("Admit", c, ok=int(f["ok"]))
        continue
    if a == "Park":
        if pending_reconnect is None:
            init_parked.add(port)                  # a first connection's
            continue
        c, pending_reconnect = pending_reconnect, None
        park_port[port] = c
        emit("Park", c, ok=int(f["acked"]))
        continue
    if not started:
        if a == "EndReq" and client_of.get(port) == "c1":
            started = True
        else:
            continue
    if a == "Write":
        writes += 1
        emit("Write", st=st(f["mask"]))
    elif a == "Push":
        emit("Push")
    elif a == "Take":
        if after_down is not None:
            after_down = st(f["mask"])
        else:
            emit("Take", st=st(f["mask"]))
    elif a == "Ack":
        if after_down is not None:
            emit("ChanUp", st=after_down)
            after_down = None
        else:
            emit("Ack")
    elif a == "RecvAck":
        emit("RecvAck", st=st(f["mask"]))
    elif a == "ChanDown":
        downs += 1
        emit("ChanDown")
        after_down = -1
    elif a in ("EndReq", "IdleCheck", "BeginReq", "Close"):
        c = client_of.get(port)
        if c is None:
            continue
        if a == "BeginReq":
            if f["ok"] == "1":
                emit("BeginReq", c, ok=1)
                busy.add(c)
            else:
                refused_begin[c] = True
            continue
        if a == "EndReq":
            if c in busy:
                busy.discard(c)
                emit("EndTran", c, reset=0)
            emit("EndReq", c)
        elif a == "IdleCheck":
            emit("IdleCheck", c, refused=int(f["refused"]))
        elif a == "Close":
            if c in busy and f["yielded"] == "0":
                busy.discard(c)
                emit("EndTran", c, reset=1)
            elif f["yielded"] == "1":
                refused_begin.pop(c, None)
                emit("Close", c)
            client_of.pop(port, None)
with open(out, "w") as o:
    for k, (a, p, f) in enumerate(res):
        o.write("TLATRACE seq=%d a=%s p=%s%s\n" % (k + 1, a, p, "".join(" %s=%s" % kv for kv in f.items())))
sys.stderr.write("MaxW=%d MaxGen=%d\n" % (max(writes, 1), max(downs, 1)))
