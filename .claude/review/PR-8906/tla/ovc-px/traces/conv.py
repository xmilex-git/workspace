# Turn `perf script -F time,event,trace` output of the r6 uprobes (record.sh) into TLATRACE lines for OvcPxTrace.
#   r6fl  sort_run_flush:20         -> Flush  p=<worker> coded=<0|1> off=<nk_off after the run>
#   r6mg / r6md  sort_exphase_merge(_elim_dup) after use_tree -> WMerge (worker, before the combine),
#                PoolMerge (a px_sort_param slot, after it) or Final (the leader's sort_param)
#   r6cb  sort_listfile:206         -> Combine comb=<ovc_tree after the OR>
#   r6pb  sort_copy_sort_param      -> (not an action) the px_sort_param array the slots index
# A worker is the index of its px_sort_param slot: the slots are one array, sizeof (SORT_PARAM) apart.
# usage: python -I conv.py <perf.script> <sizeof SORT_PARAM> [rec_home]
import re, sys

path, size = sys.argv[1], int(sys.argv[2])
rec_home = int(sys.argv[3]) if len(sys.argv) > 3 else 2
ev = []
for line in open(path, errors="replace"):
    m = re.search(r"([0-9]+\.[0-9]+):\s+probe_libcubrid:(r6\w+):.*?\)\s*(.*)$", line)
    if not m:
        continue
    f = dict(kv.split("=", 1) for kv in m.group(3).split() if "=" in kv)
    ev.append((float(m.group(1)), m.group(2), f))
ev.sort(key=lambda x: x[0])
cbs = [e for e in ev if e[1] == "r6cb"]
assert len(cbs) == 1, "one parallel sort per run: %d combine events" % len(cbs)
leader = int(cbs[0][2]["sp"], 16)
n = int(cbs[0][2]["n"])
slots = sorted({int(e[2]["sp"], 16) for e in ev if e[1] in ("r6fl", "r6mg", "r6md")} - {leader})
pbs = [e for e in ev if e[1] == "r6pb"]
assert len(pbs) == 1 and int(pbs[0][2]["n"]) == n
base = int(pbs[0][2]["base"], 16)  # px_sort_param, logged by sort_copy_sort_param ()
for s in slots:
    assert (s - base) % size == 0 and (s - base) // size < n, hex(s)
def worker(sp):
    return (int(sp, 16) - base) // size + 1
out = []
combined = False
for t, name, f in ev:
    if name == "r6fl":
        coded = int(f["on"]) == 1 and int(f["rt"]) == rec_home and int(f["ovcn"]) == int(f.get("numrecs", f.get("numrecs_s32")))
        out.append("a=Flush p=%d coded=%d off=%d" % (worker(f["sp"]), coded, int(f["off"])))
    elif name in ("r6mg", "r6md"):
        sp = int(f["sp"], 16)
        if sp == leader:
            out.append("a=Final p=0 use=%d" % int(f["use"]))
        elif not combined:
            out.append("a=WMerge p=%d use=%d" % (worker(f["sp"]), int(f["use"])))
        else:
            out.append("a=PoolMerge p=%d use=%d" % (worker(f["sp"]), int(f["use"])))
    elif name == "r6cb":
        combined = True
        out.append("a=Combine p=0 comb=%d" % int(f["comb"]))
print("# workers=%d (slots seen %d) events=%d" % (n, len(slots), len(out)))
for i, o in enumerate(out, 1):
    print("TLATRACE seq=%d %s" % (i, o))
