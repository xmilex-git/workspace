# python3 -I census.py <tlsdiff tsv>...: per TLS symbol, in how many sessions it differed at the end of
# driver_session_run from the session's start, and in which smoke cases (the census input of #672)
import sys, collections
seen = collections.defaultdict(set); cases = collections.defaultdict(set); size = {}; sessions = set()
for f in sys.argv[1:]:
    case = "?"
    for line in open(f):
        p = line.rstrip("\n").split("\t")
        if p[0].startswith("CASE"): case = p[0].split()[1]; continue
        if len(p) >= 3 and p[2] in ("END", "OUT_OF_SCOPE"): sessions.add((f, case, p[0])); continue
        if len(p) < 5: continue
        n, tid, off, sz, name = p[0], p[1], p[2], p[3], p[4]
        seen[name].add((f, case, n)); cases[name].add(case); size[name] = int(sz)
print("sessions", len(sessions), "symbols", len(seen))
for name in sorted(seen, key=lambda k: (-len(seen[k]), k)):
    cs = sorted(cases[name], key=lambda c: int(c) if c.isdigit() else 0)
    print("%4d\t%6d\t%s\t%s" % (len(seen[name]), size[name], name, ",".join(cs[:12]) + ("..." if len(cs) > 12 else "")))
