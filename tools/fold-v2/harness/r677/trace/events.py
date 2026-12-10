# events.py <model> <raw.log> <out.log> — turn the TLATRACE lines of an instrumented run into the events of one model
# of docs/tla/CBRD-27430-I9 (MAP.md "Trace validation").  Lines of all processes are ordered by CLOCK_MONOTONIC;
# identities are renamed into the model's: a session's token (LogUnit) or thread (CrashSql) -> 1, 2, ... in the
# order the sessions started, a seq -> 0 for the broker's start and 1, 2, ... in the order the seqs were taken, a
# session id -> its session's number, a slot node -> 1, 2, ... in the order the nodes were first taken.
# Prints the constants on stderr.
import re
import sys

model, raw_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
raw = []
for line in open(raw_path, errors="replace"):
    m = re.match(r"TLATRACE (\d+) (\d+) (\d+) (\w+)(.*)", line.strip())
    if m:
        f = dict(kv.split("=", 1) for kv in m.group(5).split())
        raw.append((int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4), f))
raw.sort(key=lambda r: r[0])
out = []


def ev(a, **k):
    out.append((a, k))


def finish(consts):
    with open(out_path, "w") as dst:
        for n, (a, k) in enumerate(out, 1):
            dst.write("TLATRACE seq=%d a=%s p=0 %s\n" % (n, a, " ".join("%s=%s" % kv for kv in k.items())))
    print("# %s events=%d" % (consts, len(out)), file=sys.stderr)


if model == "LogUnit":
    qmap, tok2s, sid2s = {}, {}, {}
    control = set()          # the broker's control thread(s)
    inits = sql = other = targets = 0
    unknown_sid = {}

    def Q(x):
        x = int(x)
        if x == 0:
            return 0
        if x not in qmap:
            qmap[x] = len(qmap)
        return qmap[x]

    for ns, pid, tid, a, f in raw:
        if a == "BInit":
            if inits == 0:
                qmap[int(f["q"])] = 0
            else:
                Q(f["q"])
                ev("BRestart")
            inits += 1
        elif a == "AChange":
            if f["sql"] == "1":
                sql += 1
                ev("AChangeSql")
            else:
                other += 1
                ev("AChangeOther")
        elif a == "ATarget":
            targets += 1
            sid = int(f["sid"])
            if sid not in sid2s:
                # no session has the id: the number of the next session, which has not logged in
                unknown_sid[sid] = len(tok2s) + 1
            ev("ATarget", id=sid2s.get(sid, unknown_sid.get(sid)))
        elif a == "CStart":
            control.add((pid, tid))
            if f["kind"] == "C":
                ev("CStartPush")
            else:
                sid = int(f["sid"])
                ev("CStartTarget", id=sid2s.get(sid, unknown_sid.get(sid)))
        elif a == "Snap":
            q, sq = Q(f["q"]), Q(f["sq"])
            if (pid, tid) in control:
                ev("CSnap", q=q, sq=sq)
        elif a == "SnapT":
            ev("CSnap", q=Q(f["q"]), sq=0)
        elif a in ("CSend", "CReply", "CTimeout"):
            ev(a)
        elif a == "CDone":
            ev("CDone", aff=f["aff"])
        elif a == "SStart":
            assert f["direct"] == "0", "a direct session is not a session of the model"
            tok2s[(pid, f["tok"])] = len(tok2s) + 1
            ev("SStart", s=tok2s[(pid, f["tok"])], q=Q(f["q"]), sq=Q(f["sq"]))
        elif a == "SLogin":
            if (pid, f["tok"]) in tok2s:
                sid2s[int(f["sid"])] = tok2s[(pid, f["tok"])]
                ev("SLogin", s=tok2s[(pid, f["tok"])])
        elif a == "SFinish":
            if (pid, f["tok"]) in tok2s:
                ev("SFinish", s=tok2s[(pid, f["tok"])])
        elif a == "HBegin":
            ev("HBegin", q=Q(f["q"]))
        elif a == "HWrite":
            ev("HWrite", s=tok2s[(pid, f["tok"])], take=f["take"])
        elif a == "HFlag":
            ev("HFlag", s=tok2s[(pid, f["tok"])])
        elif a == "HEnd":
            ev("HEnd")
        elif a == "TClear":
            ev("TClear", s=tok2s[(pid, f["tok"])])
        elif a == "TRead":
            ev("TRead", s=tok2s[(pid, f["tok"])], q=Q(f["q"]), oq=Q(f["oq"]))
    finish("NS=%d ND=1 MaxSql=%d MaxOther=%d MaxT=%d MaxRestart=%d" % (len(tok2s), sql, other, targets, inits - 1))

elif model == "CrashSql":
    t2s, n2i, reqs, pwd = {}, {}, {}, []
    server = None
    for ns, pid, tid, a, f in raw:
        if not a.startswith("K"):
            continue
        if a in ("KAcquire", "KAlloc"):
            t2s[(pid, tid)] = len(t2s) + 1
            if f["n"] not in n2i:
                n2i[f["n"]] = len(n2i) + 1
            ev("AcquireCas" if a == "KAcquire" else "AllocNew", s=t2s[(pid, tid)], n=n2i[f["n"]])
        elif a in ("KPush", "KIdentify", "KPubPtr", "KPubLen", "KClear", "KRelease"):
            ev(a[1:], s=t2s[(pid, tid)])
        elif a == "KBegin":
            s = t2s[(pid, tid)]
            reqs[s] = reqs.get(s, 0) + 1
            if f["pub"] == "0":
                pwd.append((s, reqs[s]))
            ev("Begin", s=s, pub=f["pub"])
        elif a == "KCrash":
            ev("Crash", c=t2s.get((pid, tid), 0))
        elif a == "KPick":
            ev("HPick", n=n2i[f["n"]])
        elif a == "KInUse":
            ev("HInUse", use=f["use"])
        elif a == "KLen":
            ev("HLen", len=f["len"])
        elif a == "KPtr":
            ev("HPtr")
        elif a == "KCopy":
            ev("HCopy", ok=f["ok"])
        elif a == "KDone":
            ev("HDone")
    maxreq = max(reqs.values()) if reqs else 1
    finish("NS=%d NN=%d MaxReq=%d PwdBufs={%s}" % (len(t2s), len(n2i), maxreq,
                                                     ", ".join(str((s - 1) * maxreq + r) for s, r in pwd)))
