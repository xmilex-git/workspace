# mk.py <run>... : from the recorded runs (.git_ignored_dir/scratch/r680/trace/<run>/<run>.raw, run.sh) build
# docs/tla/CBRD-27430-I12/traces/*.log, HaNoticeTraceData.tla, the witness-trace cfgs and the reject cfgs. The reject
# runs are corrupted copies of the first run: a close before the ack that ends it, an idle check's verdict flipped, a
# refused park flipped to acked.
import os, re, subprocess, sys
WS = "/home/cubrid/dev/workspace"; D = WS + "/docs/tla/CBRD-27430-I12"; H = WS + "/tools/fold-v2/harness/r680"
S = WS + "/.git_ignored_dir/scratch/r680/trace"
runs = sys.argv[1:]
os.makedirs(D + "/traces", exist_ok=True)
for f in os.listdir(D):
    if f.startswith("HaNoticeTrace.") and f.endswith(".cfg"):
        os.remove(D + "/" + f)
def cname(n): return "Run" + "".join(p.capitalize() for p in re.split(r"[-_]", n))
ops, consts = [], {}
for n in runs:
    err = subprocess.run(["python3", "-I", H + "/events.py", f"{S}/{n}/{n}.raw", f"{D}/traces/{n}.log"],
                         capture_output=True, text=True, check=True).stderr
    consts[n] = dict(re.findall(r"(\w+)=(\d+)", err))
    ops.append(f"{cname(n)}=traces/{n}.log")
def reseq(lines): return [re.sub(r"seq=\d+", "seq=%d" % (k + 1), l) for k, l in enumerate(lines)]
def corrupt(src, dst, fn):
    lines = open(f"{D}/traces/{src}.log").read().splitlines()
    out = reseq(fn(list(lines)))
    assert out != lines, dst
    open(f"{D}/traces/{dst}.log", "w").write("\n".join(out) + "\n")
    ops.append(f"{cname(dst)}=traces/{dst}.log"); consts[dst] = consts[src]
def first(lines, pat): return next(i for i, l in enumerate(lines) if re.search(pat, l))
def close_before_ack(l):
    i = first(l, r"a=RecvAck p=- st=1"); j = first(l, r"a=Close ")
    l.insert(i, l.pop(j)); return l
def flip_idle(l):
    i = first(l, r"a=IdleCheck .*refused=0"); l[i] = l[i].replace("refused=0", "refused=1"); return l
def park_acked(l):
    i = first(l, r"a=Park .*ok=0"); l[i] = l[i].replace("ok=0", "ok=1"); return l
base = runs[0]
corrupt(base, "reject-close-before-ack", close_before_ack)
corrupt(base, "reject-idle-verdict", flip_idle)
corrupt(base, "reject-park-acked", park_acked)
data = subprocess.run([WS + "/tools/tla/trace2tla", "HaNoticeTraceData"] + ops, cwd=D, capture_output=True, text=True,
                      check=True).stdout
open(D + "/HaNoticeTraceData.tla", "w").write(data)
def cfg(name, expect, op, c, note):
    open(f"{D}/HaNoticeTrace.{name}.cfg", "w").write(
        f"\\* expect: {expect}\n" + note +
        "SPECIFICATION TSpec\n"
        f"CONSTANTS Clients = {{\"c1\", \"c2\"}}  MaxW = {c['MaxW']}  MaxGen = {c['MaxGen']}  Mutant = \"none\"\n"
        f"CONSTANT TraceLog <- {op}\nINVARIANT TraceNotDone\nCHECK_DEADLOCK FALSE\n")
for n in runs:
    cfg("witness-trace-" + n, "violation TraceNotDone", cname(n), consts[n],
        "\\* deadlock-off: trace\n\\* tlc: -difftrace\n\\* timeout: 600\n")
for n in ("close-before-ack", "idle-verdict", "park-acked"):
    cfg("reject-" + n, "pass", cname("reject-" + n), consts["reject-" + n],
        "\\* deadlock-off: the trace spec stops where the corrupted run leaves the spec; that stop is the rejection\n")
print("ok", runs)
