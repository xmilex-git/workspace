# events.py <raw> <log> [type bit] — the merged TLATRACE lines of one run (broker and server, one broker) as the
# events of AdmissionPush: ordered by their timestamps, databases named s1, s2 (a database no server ran for is
# a server that is never up), changer threads named t1, t2 for the time from their first write to their send,
# the masks reduced to the bit of the run's broker type (default 1: a read-write broker), a Retry before every
# connect after the first. Dropped: a server's writes before its adoption endpoint started or after it stopped
# (no push follows them), the ends of channel threads the model has no step for.
# Prints "MaxW=<n> MaxGen=<n> Servers=<n>" to stderr.
import re, sys
raw, out = sys.argv[1], sys.argv[2]
BIT = int(sys.argv[3]) if len(sys.argv) > 3 else 1
ev = []
for line in open(raw, errors="replace"):
    m = re.search(r"TLATRACE (\d+) (\d+) (\w+)(.*)", line)
    if m:
        ev.append((int(m.group(1)), int(m.group(2)), m.group(3), dict(re.findall(r"(\w+)=(\S+)", m.group(4)))))
ev.sort(key=lambda e: e[0])
srv = {}        # db -> s<n>
def sname(db):
    if db not in srv:
        srv[db] = "s%d" % (len(srv) + 1)
    return srv[db]
pid_db = {}     # server pid -> db (from its Start)
up, pub, alive, cur = {}, {}, {}, {}
names = {}      # (pid, tid) -> t<n>
res, nw, ngen, parked = [], 0, 0, False
bit = lambda f: 1 if int(f["mask"]) & BIT else 0
def emit(a, p, **kw):
    res.append("TLATRACE seq=%d a=%s p=%s%s" % (len(res) + 1, a, p, "".join(" %s=%s" % kv for kv in kw.items())))
for ns, pid, a, f in ev:
    if a == "Start":
        pid_db[pid] = f["db"]; s = sname(f["db"]); up[s] = True; alive[s] = pub[s] = False
        emit("Start", s, s=s)
    elif a == "Stop":
        s = sname(f["db"]); up[s] = False
        for k in [k for k in names if k[0] == pid]:
            del names[k]
        if not pub.get(s):
            alive[s] = False
        ngen += 1
        emit("Stop", s, s=s)
    elif a == "Write":
        if pid not in pid_db or not up.get(sname(pid_db[pid])):
            continue
        s = sname(pid_db[pid]); k = (pid, f["tid"])
        if k not in names:
            free = [t for t in ("t1", "t2") if t not in names.values()]
            assert free, "more than two changers at once"
            names[k] = free[0]
        nw += 1
        emit("Write", names[k], s=s, t=names[k], v=bit(f))
    elif a in ("LockRead", "Send"):
        s = sname(f["db"]); k = (pid, f["tid"])
        assert k in names, (a, f)
        if a == "LockRead":
            emit(a, names[k], s=s, t=names[k], v=bit(f))
        else:
            emit(a, names[k], s=s, t=names[k]); del names[k]
    elif a == "Dial":
        s = sname(f["db"]); alive[s] = True; emit(a, "b", s=s)
    elif a == "HelloAck":
        s = sname(f["db"]); cur[s] = f["ch"]; emit(a, s, s=s)
    elif a == "HLockRead":
        s = sname(f["db"]); emit(a, s, s=s, v=bit(f))
    elif a == "HSend":
        s = sname(f["db"]); emit(a, s, s=s)
    elif a == "Publish":
        s = sname(f["db"]); pub[s] = True; emit(a, "b", s=s)
    elif a == "Deliver":
        s = sname(f["db"]); emit(a, "b", s=s, v=bit(f))
    elif a == "Notice":
        s = sname(f["db"])
        if up.get(s):
            if alive.get(s):
                ngen += 1; emit("ChanDie", "b", s=s)
        elif pub.get(s):
            emit("Notice", "b", s=s)
        alive[s] = pub[s] = False
    elif a == "SChanEnd":
        s = sname(f["db"])
        if up.get(s) and alive.get(s) and cur.get(s) == f["ch"]:
            ngen += 1; alive[s] = pub[s] = False; emit("ChanDie", s, s=s)
    elif a == "Park":
        if parked:
            emit("Retry", "c1")
        parked = True
        emit("Park", "c1", res=f["res"])
    elif a == "Admit":
        emit("Admit", "c1", s=sname(f["db"]), res=f["res"])
open(out, "w").write("\n".join(res) + "\n")
sys.stderr.write("MaxW=%d MaxGen=%d Servers=%d\n" % (nw, ngen, max(1, len(srv))))
