# mk.py — #675: from the runs of the #675 instrumented build (<scratch>/ws675/trace/<name>.raw) build the converted
# logs, the trace data modules and the witness-trace and reject cfgs of
#   TokenTableTrace (docs/tla/CBRD-27430-B4): multi restart faults brokers (correct build), nosid (knob: the mutant)
#   DispatchTrace (docs/tla/CBRD-27430-isolation): iso drestart timeout full
# The domain runs and their cfgs stay fold-v2/b4/trace/mk.py's (#675 changes no mapped file of DomainCache).
import os
import re
import subprocess

WS = "/home/cubrid/dev/workspace"
T = WS + "/.git_ignored_dir/scratch/ws675/trace"
S = WS + "/tools/fold-v2/harness/r675"
A, B, TRACED = "t675a", "t675b", "r675t"
B4 = WS + "/docs/tla/CBRD-27430-B4"
ISO = WS + "/docs/tla/CBRD-27430-isolation"
TOK = [n for n in ("multi", "restart", "faults", "brokers", "nosid") if os.path.exists(f"{T}/{n}.raw")]
DSP = [n for n in ("iso", "drestart", "stall", "full") if os.path.exists(f"{T}/{n}.raw")]
consts = {}
W = "an interleaving the run contradicts stops before the run is consumed"


def cname(n):
    return "".join(p.capitalize() for p in re.split(r"[-_]", n))


def conv(n, kind, d, args):
    os.makedirs(d + "/traces", exist_ok=True)
    cmd = ["python3", "-I", f"{S}/events_{kind}.py", f"{T}/{n}.raw", f"{d}/traces/{kind}-{n}.log"] + args
    subprocess.check_call(cmd, stderr=open(f"{T}/{n}.{kind}.consts", "w"))
    text = open(f"{T}/{n}.{kind}.consts").read()
    consts[n] = dict(re.findall(r"(\w+)=([\w,]+)", text))
    print(n, text.strip(), "events", sum(1 for _ in open(f"{d}/traces/{kind}-{n}.log")))


def corrupt(kind, d, src, dst, fn):
    lines = open(f"{d}/traces/{kind}-{src}.log").read().splitlines()
    out = fn(lines)
    assert out != lines, dst
    out = [re.sub(r"seq=\d+", "seq=%d" % i, l) for i, l in enumerate(out)]
    open(f"{d}/traces/{kind}-{dst}.log", "w").write("\n".join(out) + "\n")
    consts[dst] = consts[src]


def flip_first(pat, a, b):
    def f(lines):
        out = list(lines)
        for i, l in enumerate(out):
            if re.search(pat, l) and a in l:
                out[i] = l.replace(a, b)
                break
        return out
    return f


def swap_first(pa, pb):
    def f(lines):
        out = list(lines)
        for i, l in enumerate(out):
            if re.search(pa, l):
                for j in range(i + 1, len(out)):
                    if re.search(pb, out[j]):
                        out[i], out[j] = out[j], out[i]
                        return out
        return out
    return f


def data(d, mod, kind, names):
    rel = os.path.relpath(d, WS)
    ops = " ".join(f"{cname(n)}={rel}/traces/{kind}-{n}.log" for n in names)
    subprocess.check_call(f"cd {WS} && tools/tla/trace2tla {mod} {ops} > {d}/{mod}.tla", shell=True)


def header(expect, note):
    return f"\\* expect: {expect}\n\\* deadlock-off: {note}\n\\* tlc: -difftrace\n\\* timeout: 1800\nSPECIFICATION TSpec\n"


# ---- TokenTable ----
for n in TOK:
    conv(n, "token", B4, [A, B, TRACED])
trej = []
if "multi" in TOK:
    corrupt("token", B4, "multi", "end-other-db", flip_first(r"a=SEnd ", "e=1", "e=2"))
    trej.append(("end-other-db", "a SESSION_END of one database logged as the other's"))
    corrupt("token", B4, "multi", "wrong-sid-hit", flip_first(r"a=CnSend .*hit=0", "hit=0", "hit=1"))
    trej.append(("wrong-sid-hit", "a cancel with another session id logged as an interrupt"))
if "restart" in TOK:
    def survivor_uncounted(lines):
        out = list(lines)
        for i, l in enumerate(out):
            if re.search(r"a=(XDial|DDial) .*res=ok", l) and any("a=BRestart" in x for x in out[:i]):
                del out[i]
                return out
        return out
    corrupt("token", B4, "restart", "survivor-uncounted", survivor_uncounted)
    trej.append(("survivor-uncounted", "the dial that re-syncs the survivor's server after the restart dropped"))
if "brokers" in TOK:
    def taken_as_ok(lines):
        out = list(lines)
        for i, l in enumerate(out):
            m = re.search(r"a=DTaken .*t=(\d+)", l)
            if m:
                for j in range(i + 1, len(out)):
                    if "a=DSendOk " in out[j]:
                        out[j] = re.sub(r"t=\d+", "t=" + m.group(1), out[j])
                        return out
        return out
    corrupt("token", B4, "brokers", "taken-as-ok", taken_as_ok)
    trej.append(("taken-as-ok", "the handoff after a TOKEN_TAKEN logged with the token another session of the server has"))
if TOK:
    data(B4, "TokenTableTraceData", "token", TOK + [r[0] for r in trej])
for f in os.listdir(B4):
    if f.startswith("TokenTableTrace.") and f.endswith(".cfg"):
        os.remove(f"{B4}/{f}")


def tcfg(name, expect, n, note, mutant="none", inv="TraceNotDone"):
    c = consts[n]
    open(f"{B4}/TokenTableTrace.{name}.cfg", "w").write(
        header(expect, note)
        + f"CONSTANTS ND = 2  NT = {c['NT']}  NP = {c['NP']}  NSid = 2  MaxConn = {c['MaxConn']}  MaxCrash = {c['MaxCrash']}  "
          f"MaxBR = {c['MaxBR']}  MaxKill = {c['MaxKill']}  MaxHang = {c['MaxHang']}  MaxCancel = {c['MaxCancel']}  "
          f"MaxOther = {c['MaxOther']}  Mutant = \"{mutant}\"\n"
          f"CONSTANT TraceLog <- {cname(n)}\nINVARIANT {inv}\nCHECK_DEADLOCK FALSE\n")


for n in TOK:
    if n == "nosid":
        tcfg("witness-trace-nosid-mutant", "violation TraceNotWrongCancel", n, W, "no_sid_check", "TraceNotWrongCancel")
        tcfg("reject-nosid-as-correct", "pass", n, "the run of the server without the session id check is not a run of the model")
    else:
        tcfg(f"witness-trace-{n}", "violation TraceNotDone", n, W)
for n, note in trej:
    tcfg(f"reject-{n}", "pass", n, note)

# ---- Dispatch ----
for n in DSP:
    conv(n, "dispatch", ISO, [A, B])
drej = []
if "iso" in DSP:
    corrupt("dispatch", ISO, "iso", "b-behind-a", swap_first(r"a=Reply .*x=A ok=1", r"a=Take .*w=B "))
    drej.append(("b-behind-a", "the handoff of B's connection logged after A's reply: the lane of B took it while A's was out"))
if "stall" in DSP:
    corrupt("dispatch", ISO, "stall", "timeout-other-db", flip_first(r"a=Timeout ", "x=A", "x=B"))
    drej.append(("timeout-other-db", "the timeout of the HANDOFF to A's stopped server logged as B's"))
if DSP:
    data(ISO, "DispatchTraceData", "dispatch", DSP + [r[0] for r in drej])
for f in os.listdir(ISO):
    if f.startswith("DispatchTrace.") and f.endswith(".cfg"):
        os.remove(f"{ISO}/{f}")


def dcfg(name, expect, n, note, qmax):
    c = consts[n]
    conns = ", ".join(f'"{x}"' for x in c["Conns"].split(","))
    dba = ", ".join(f'"{x}"' for x in c.get("DbA", "").split(",") if x)
    open(f"{ISO}/DispatchTrace.{name}.cfg", "w").write(
        header(expect, note)
        + f"CONSTANTS Conns = {{{conns}}}  DbA = {{{dba}}}  Refusing = {{}}  Slow = {{\"A\", \"B\"}}  QMax = {qmax}  Mutant = \"none\"\n"
          f"CONSTANT TraceLog <- {cname(n)}\nINVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n")


for n in DSP:
    dcfg(f"witness-trace-{n}", "violation TraceNotDone", n, W, 2 if n == "full" else 3)
for n, note in drej:
    dcfg(f"reject-{n}", "pass", n, note, 3)
print("ok")
