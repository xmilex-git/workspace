# events_token.py <raw.log> <out.log> <dbA> <dbB> <broker> — order the TLATRACE lines of the traced cub_broker
# (<broker>), the two servers and the run script by CLOCK_MONOTONIC and rename them into TokenTable's steps
# (docs/tla/CBRD-27430-B4/MAP.md "Trace validation"; #673: the broker draws the token; #675: a lane per database, no
# scan: a dial on a thread that is not the job's lane is XDial, and two jobs at once are refused). A real token held by a live
# session keeps one model token, whatever its database; a new one becomes the lowest model token no live session
# has and no entry of the broker's table (as the model sees it) has. The sessions another broker or a DIRECT_CONNECT
# starts on a server (the server's SAck of another broker name) are OStart and OEnd; client ports
# become the lowest free model port; a session id is 0 (a driver that is asked for none) or 1, a request's is 0 (none), 1 (the session's) or 2
# (another). Prints the constants on stderr.
import re
import sys

raw = []
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"TLATRACE (\d+) (\d+) (?:T(\d+) )?(\w+)(.*)", line.strip())
    if m and not m.group(4).startswith("I"):
        f = dict(kv.split("=", 1) for kv in m.group(5).split() if "=" in kv)
        f["tid"] = m.group(3) or "0"
        raw.append((int(m.group(1)), m.group(4), f))
raw.sort(key=lambda r: r[0])
DB = {sys.argv[3]: 1, sys.argv[4]: 2}
TRACED = sys.argv[5]


def mine(f):
    return f.get("broker", TRACED) == TRACED

out = []


def ev(a, **k):
    out.append((a, k))


# the session's login line, by (db, real token), in order of appearance
logins = {}
for _, a, f in raw:
    if a == "SLogin" and f["db"] in DB and mine(f):
        logins.setdefault((DB[f["db"]], int(f["tok"])), []).append((int(f["sid"]), int(f["req"])))
ends_later = [(i, DB[f["db"]], int(f["tok"])) for i, (_, a, f) in enumerate(raw) if a == "End" and f["db"] in DB]
cancels = [(i, DB[f["db"]], int(f["tok"]), int(f["hit"])) for i, (_, a, f) in enumerate(raw) if a == "SCancel" and f["db"] in DB]

up = {1: True, 2: True}
started = {1: False, 2: False}
tokmap = {}        # (db, real token) -> model token of the live incarnation
sess = {}          # (db, t) -> (model port, real sid, req)
oth = set()        # (db, t): a session of another broker or of a DIRECT_CONNECT
glob = {}          # real token -> model token, while a live session has it
tbm = set()        # (db, t): the entries of the broker's table, as the model has them
nother = 0
injob = False      # the dispatch thread runs a job
port_of = {}       # real port -> model port, of live sessions
ch = {1: False, 2: False}
chgen = {1: 0, 2: 0}
skipdrop = {1: False, 2: False}
bstarted = False
jobdb, jobport, jobtid = 1, 1, "0"
cnt = dict(conn=0, cr=0, br=0, k=0, h=0, can=0)
nt, np_ = 1, 1
pending_look = None


def free_port(real):
    used = {v[0] for v in sess.values()}
    p = 1
    while p in used:
        p += 1
    return p


def end_session(d, t):
    sess.pop((d, t), None)
    release()


def release():
    held = {t for (_, t) in sess} | {t for (_, t) in oth}
    for tok in [k for k, t in glob.items() if t not in held]:
        del glob[tok]


def model_token(tok):
    if tok in glob:
        return glob[tok]
    t = 1
    while t in glob.values() or any(u == t for (_, u) in tbm):
        t += 1
    glob[tok] = t
    return t


def admit(d):
    for k in [k for k in tbm if k[0] == d]:
        tbm.discard(k)
    for (e, t) in sess:
        if e == d:
            tbm.add((e, t))


def drop(d):
    for k in [k for k in tbm if k[0] == d]:
        tbm.discard(k)


for i, (ns, a, f) in enumerate(raw):
    d = DB.get(f.get("db", ""), 0)
    if a == "BStart":
        if bstarted:
            ev("BRestart")
            cnt["br"] += 1
            ch = {1: False, 2: False}
            skipdrop = {1: False, 2: False}
            tbm.clear()

            injob = False
        bstarted = True
    elif a == "SStart" and d:
        if started[d]:
            ev("SRestart", e=d)
            up[d] = True
        started[d] = True
    elif a == "XCrash" and d:
        ev("SCrash", e=d)
        cnt["cr"] += 1
        up[d] = False
        for k in [k for k in sess if k[0] == d]:
            del sess[k]
        for k in [k for k in tokmap if k[0] == d]:
            del tokmap[k]
        for k in [k for k in oth if k[0] == d]:
            oth.discard(k)
        release()
    elif a in ("XHang", "XUnhang") and d:
        ev("Hang", e=d)
        cnt["h"] += 1
    elif a == "DStart" and d:
        if injob:
            sys.exit("two jobs at once (lanes %s and %s): TokenTable has one dispatcher" % (jobtid, f["tid"]))
        injob = True
        jobtid = f["tid"]
        jobdb, jobport = d, free_port(int(f["port"]))
        ev("DStart", d=d, port=jobport)
        cnt["conn"] += 1
        np_ = max(np_, jobport)
    elif a == "Dial" and d:
        res = f["res"]
        if injob and f["tid"] == jobtid and d == jobdb:
            ev("DDial", res=res)
            injob = res in ("ok", "live")
        elif res == "live" or ch[d]:
            continue           # a dial outside the job that finds the channel: no step
        else:
            ev("XDial", e=d, res=res)
        if res == "ok":
            ch[d] = True
            chgen[d] = int(f["gen"])
            skipdrop[d] = False
            admit(d)
    elif a == "DWait":
        ev("DWait")
    elif a == "DGiveUp":
        ev("DGiveUp")
        injob = False
    elif a == "DSendOk" and d:
        tok = int(f["tok"])
        lg = logins.get((d, tok), [])
        sid, req = lg.pop(0) if lg else (0, 0)
        t = model_token(tok)
        nt = max(nt, t)
        tokmap[(d, tok)] = t
        sess[(d, t)] = (jobport, sid, req)
        tbm.add((d, t))
        ev("DSendOk", t=t, sid=1 if req else 0)
        injob = False
    elif a == "DTaken" and d:
        tok = int(f["tok"])
        if tok in glob:
            ev("DTaken", t=glob[tok])
    elif a == "SAck" and d and not mine(f):
        t = model_token(int(f["tok"]))
        nt = max(nt, t)
        oth.add((d, t))
        nother += 1
        ev("OStart", e=d, t=t)
    elif a == "DSendNo":
        ev("DSendNo")
        injob = False
    elif a == "DSendFail" and d:
        injob = False
        if ch[d]:
            if not up[d]:
                ev("DSendDead")
            else:
                ev("Kill", e=d)
                cnt["k"] += 1
                ev("DSendNo")
            ch[d] = False
            skipdrop[d] = True
            drop(d)
        else:
            ev("DSendNo")
    elif a == "RDrop" and d:
        if f.get("pub", "1") != "1" or int(f["gen"]) != chgen[d] or not ch[d]:
            continue           # a channel that was never published, or one a failed request already took down
        ch[d] = False
        drop(d)
        if up[d]:
            ev("Kill", e=d)
            cnt["k"] += 1
        else:
            ev("RDie", e=d)
    elif a == "End" and d:
        t = tokmap.get((d, int(f["tok"])))
        if t is not None and (d, t) in sess:
            ev("SEnd", e=d, t=t)
            if ch[d] and up[d]:
                tbm.discard((d, t))
            end_session(d, t)
    elif a == "SFin" and d and f.get("broker", TRACED) not in (TRACED, "-"):
        t = glob.get(int(f["tok"]))
        if t is not None and (d, t) in oth:
            oth.discard((d, t))
            ev("OEnd", e=d, t=t)
            release()
    elif a == "SFin" and d:
        tok = int(f["tok"])
        t = tokmap.get((d, tok))
        if t is None or (d, t) not in sess:
            continue
        if any(j > i and dd == d and tt == tok for j, dd, tt in ends_later):
            continue           # the broker's End stands for it
        ev("SEnd", e=d, t=t)
        if ch[d] and up[d]:
            tbm.discard((d, t))
        end_session(d, t)
    elif a == "CnLook":
        cands = int(f["cands"])
        pending_look = None
        if cands == 0:
            continue
        tok = int(f["tok"])
        tdb = DB.get(f["db"], 0)
        keys = [k for k in tokmap if k[1] == tok and (tdb == 0 or k[0] == tdb)]
        if not keys:
            continue
        t = tokmap[keys[0]]
        q = 0
        if int(f["port"]) != 0:
            q = sess[(keys[0][0], t)][0]
        pending_look = dict(t=t, q=q, db=keys[0][0], tok=tok, cands=cands)
        cnt["can"] += 1
        if cands > 1:
            ev("CnLook", t=t, q=q, s=0, refused=1)
            pending_look = None
    elif a == "CnSend" and d and pending_look is not None:
        pl = pending_look
        pending_look = None
        port, sid, req = sess.get((pl["db"], pl["t"]), (0, 0, 0))
        has = f["has"] == "1"
        same = has and int(f["sid"]) == sid
        if req:
            s = 1 if same else (2 if has else 0)
        else:
            s = 0 if (same or not has) else 2
        hit = next((h for j, dd, tt, h in cancels if j > i and dd == d and tt == pl["tok"]), 0)
        ev("CnLook", t=pl["t"], q=pl["q"], s=s, refused=0)
        ev("CnSend", hit=hit)

with open(sys.argv[2], "w") as o:
    for n, (a, k) in enumerate(out):
        o.write("TLATRACE seq=%d a=%s p=0%s\n" % (n, a, "".join(" %s=%s" % kv for kv in k.items())))
print("ND=2 NT=%d NP=%d NSid=2 MaxConn=%d MaxCrash=%d MaxBR=%d MaxKill=%d MaxHang=%d MaxCancel=%d MaxOther=%d"
      % (nt, max(np_, 2), cnt["conn"], cnt["cr"], cnt["br"], cnt["k"], cnt["h"], cnt["can"], nother),
      file=sys.stderr)
