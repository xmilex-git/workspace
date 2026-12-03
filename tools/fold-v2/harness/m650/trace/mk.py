# mk.py <run>... — from the recorded runs (<name>.raw; so-named runs use the slave-only bit) build the trace data
# module, the witness-trace cfgs and the reject cfgs under docs/tla/CBRD-27430-admission.
import re, subprocess, sys, os
WS = "/home/cubrid/dev/workspace"; D = WS + "/docs/tla/CBRD-27430-admission"; T = os.path.dirname(os.path.abspath(__file__))
S = WS + "/.git_ignored_dir/scratch/fold-v2/m650"
runs = sys.argv[1:]
os.makedirs(D + "/traces", exist_ok=True)
for f in os.listdir(D):
    if f.startswith("AdmissionPushTrace.") and f.endswith(".cfg"):
        os.remove(D + "/" + f)
ops, consts = [], {}
def cname(n): return "Run" + "".join(p.capitalize() for p in re.split(r"[-_]", n))
for n in runs:
    subprocess.check_call(["python3", "-I", S + "/events.py", f"{T}/{n}.raw", f"{D}/traces/{n}.log", "4" if n.startswith("so") else "1"],
                          stderr=open(f"{T}/{n}.consts", "w"))
    ops.append(f"{cname(n)}=docs/tla/CBRD-27430-admission/traces/{n}.log")
    consts[n] = dict(re.findall(r"(\w+)=(\d+)", open(f"{T}/{n}.consts").read()))
def reseq(lines):
    return [re.sub(r"seq=\d+", "seq=%d" % (k + 1), l) for k, l in enumerate(lines)]
def corrupt(src, dst, fn):
    lines = open(f"{D}/traces/{src}.log").read().splitlines()
    out = reseq(fn(lines))
    assert out != lines, dst
    open(f"{D}/traces/{dst}.log", "w").write("\n".join(out) + "\n")
    ops.append(f"{cname(dst)}=docs/tla/CBRD-27430-admission/traces/{dst}.log")
    consts[dst] = consts[src]
def flip_nth(pat, a, b, nth=1):
    def f(lines):
        out = list(lines); k = 0
        for i, l in enumerate(out):
            if re.search(pat, l) and a in l:
                k += 1
                if k == nth:
                    out[i] = l.replace(a, b)
        return out
    return f
def drop_nth(pat, nth=1):
    def f(lines):
        out = []; k = 0
        for l in lines:
            if re.search(pat, l):
                k += 1
                if k == nth:
                    continue
            out.append(l)
        return out
    return f
def swap_send_deliver(lines):
    # the first changer's Send after the delivery it caused
    out = list(lines)
    i = next(k for k, l in enumerate(out) if " a=Send " in l)
    j = next(k for k in range(i + 1, len(out)) if " a=Deliver " in out[k])
    out[i], out[j] = out[j], out[i]
    return out
rejects = {}
if "rw" in runs:
    # the broker acks although its copy says every server refuses
    corrupt("rw", "ack-on-refusing-copy", flip_nth(r" a=Park ", "res=ackref", "res=acked"))
    # a delivery carries another value than the one read under the mutex
    corrupt("rw", "deliver-other-value", flip_nth(r" a=Deliver .* v=1", "v=1", "v=0"))
    # a state change with no push: the next read under the mutex is gone
    corrupt("rw", "push-dropped", drop_nth(r" a=LockRead "))
    # the broker reads an ADMISSION before the server sent it
    corrupt("rw", "deliver-before-send", swap_send_deliver)
    rejects = {"ack-on-refusing-copy": "the ack while the broker's copy says the server refuses",
               "deliver-other-value": "a delivered value the server never read",
               "push-dropped": "a send with no read under the mutex before it",
               "deliver-before-send": "an ADMISSION delivered before its send"}
if "race" in runs:
    # the session set up on the server that refuses (the stale copy let the ack through)
    corrupt("race", "admitted-on-refusing", flip_nth(r" a=Admit ", "res=postref", "res=in"))
    rejects["admitted-on-refusing"] = "a session logged as set up on a server that refuses its type"
subprocess.check_call([WS + "/tools/tla/trace2tla", "AdmissionPushTraceData"] + ops, stdout=open(D + "/AdmissionPushTraceData.tla", "w"), cwd=WS)
def cfg(n, expect, extra):
    c = consts[n]
    srv = '{"s1"}' if int(c["Servers"]) < 2 else '{"s1", "s2"}'
    return (f"\\* expect: {expect}\n{extra}\\* tlc: -difftrace\n\\* timeout: 3600\nSPECIFICATION TSpec\n"
            f"CONSTANTS Servers = {srv}  Changers = {{\"t1\", \"t2\"}}  Clients = {{\"c1\"}}  MaxW = {c['MaxW']}  MaxGen = {c['MaxGen']}  Mutant = \"none\"\n"
            f"CONSTANT TraceLog <- {cname(n)}\nINVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n")
for n in runs:
    open(f"{D}/AdmissionPushTrace.witness-trace-{n}.cfg", "w").write(
        cfg(n, "violation TraceNotDone", "\\* deadlock-off: an interleaving the run contradicts stops before the run is consumed\n"))
for n, why in rejects.items():
    open(f"{D}/AdmissionPushTrace.reject-{n}.cfg", "w").write(cfg(n, "pass", f"\\* deadlock-off: {why}\n"))
print("runs", runs, "rejects", list(rejects))
