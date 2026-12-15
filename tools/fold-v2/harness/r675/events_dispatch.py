# events_dispatch.py <raw.log> <out.log> <dbA> <dbB> — order the TLATRACE lines of the traced cub_broker by
# CLOCK_MONOTONIC and rename its I* and D* lines into the steps of Dispatch (docs/tla/CBRD-27430-isolation/MAP.md
# "Trace validation"). A connection is named c1, c2 ... by its client port in order of arrival; database A is <dbA>.
# Steps the build takes without a line of their own are written from the lines around them: a lane's Resume before
# its HANDOFF when it dialed first, and after the outcome of its connection. A run over a broker restart is checked
# from the last start of the broker on. Prints the constants on stderr.
import re
import sys

raw = []
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"TLATRACE (\d+) (\d+) T(\d+) (\w+)(.*)", line.strip())
    if m:
        f = dict(kv.split("=", 1) for kv in m.group(5).split() if "=" in kv)
        raw.append((int(m.group(1)), int(m.group(3)), m.group(4), f))
raw.sort(key=lambda r: r[0])
X = {sys.argv[3]: "A", sys.argv[4]: "B"}

out = []
conn = {}            # client port -> c<n>
dba = set()
ch = {"A": "none", "B": "none"}
lane = {}            # x -> [state, connection]: state idle | dial | handoff
recv_wait = None     # the connection the receiver waits for, after its dials
qmax = 3


def ev(a, **k):
    out.append((a, k))


def cname(port):
    if port not in conn:
        conn[port] = "c%d" % (len(conn) + 1)
    return conn[port]


def fail(msg):
    sys.exit("events_dispatch: " + msg)


# the receiver's dials: each IRDial is followed, on the same thread, by the IArrive of its connection
arrive_of = {}
for i, (_, tid, a, f) in enumerate(raw):
    if a == "IRDial":
        for j in range(i + 1, len(raw)):
            if raw[j][1] == tid and raw[j][2] == "IArrive":
                arrive_of[i] = int(raw[j][3]["port"])
                break

pending_arrive = set()   # IArrive lines already written as the Arrive of an IRDial
for i, (_, tid, a, f) in enumerate(raw):
    x = X.get(f.get("db", ""))
    if a == "BStart":
        # the model has one broker process: a run over a broker restart is checked from the last start on
        out.clear()
        conn.clear()
        dba.clear()
        ch = {"A": "none", "B": "none"}
        lane.clear()
        recv_wait = None
        pending_arrive.clear()
    elif a == "IRDial":
        c = cname(arrive_of[i])
        ev("Arrive", c=c)
        for y in ch:
            if ch[y] == "none":
                ch[y] = "dialing"
        recv_wait = c
        pending_arrive.add(arrive_of[i])
    elif a == "IRecvGo":
        ev("RecvGo")
        recv_wait = None
    elif a == "IArrive":
        port = int(f["port"])
        if port in pending_arrive:
            pending_arrive.discard(port)
            continue
        ev("Arrive", c=cname(port))
    elif a == "IRoute":
        if f["res"] == "nosock":
            fail("a database with no adoption socket is not in the model")
        c = cname(int(f["port"]))
        if x == "A":
            dba.add(c)
        ev("RouteStep", c=c)
    elif a == "DStart" and x:
        c = cname(int(f["port"]))
        if x == "A":
            dba.add(c)
        st = lane.get(x, ["idle", None])[0]
        if st != "idle":
            fail("lane %s takes %s while it holds %s" % (x, c, lane[x][1]))
        if ch[x] == "live":
            lane[x] = ["take", c]          # its HANDOFF is the Take
        else:
            ev("Take", w=x, c=c)
            if ch[x] == "none":
                ch[x] = "dialing"
            lane[x] = ["dial", c]
    elif a == "Dial" and x:
        if f["res"] == "ok":
            if ch[x] != "dialing":
                fail("a dial of %s ended that the model has not started" % x)
            ev("Reply", x=x, ok=1)
            ch[x] = "live"
    elif a == "ITimeout" and x:
        ev("Timeout", x=x)
        ch[x] = "none"
    elif a == "IHandoff" and x:
        c = cname(int(f["port"]))
        st, held = lane.get(x, ["idle", None])
        if held != c:
            fail("HANDOFF of %s on lane %s that holds %s" % (c, x, held))
        if st == "dial":
            ev("Resume", w=x)
        ev("Take", w=x, c=c)
        lane[x] = ["handoff", c]
    elif a == "IReply" and x and f["op"] in ("10", "11"):
        ev("Reply", x=x, ok=1 if f["op"] == "10" else 0)
    elif a == "IDone" and x:
        res = f["res"]
        if res == "seatwait":
            fail("a wait for a seat is not in the model")
        ev("Resume", w=x)
        lane[x] = ["idle", None]
    elif a == "RDrop" and x:
        if ch[x] == "live" and f.get("pub", "1") == "1":
            fail("a channel death outside a timeout is not in the model")

with open(sys.argv[2], "w") as o:
    for n, (a, k) in enumerate(out):
        o.write("TLATRACE seq=%d a=%s p=0%s\n" % (n, a, "".join(" %s=%s" % kv for kv in k.items())))
print("Conns=%s DbA=%s" % (",".join(sorted(conn.values(), key=lambda s: int(s[1:]))),
                           ",".join(sorted(dba, key=lambda s: int(s[1:])))), file=sys.stderr)
