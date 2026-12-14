# python3 -I cti.py <apalache run dir>: State0 in full and what State1 changes, from violation1.tla
import sys, re, glob
f = glob.glob(sys.argv[1] + "/**/violation1.tla", recursive=True)[0]
txt = open(f).read()
def state(name):
    m = re.search(r"^%s ==\n(.*?)(?=^\(\*|^State\d|^=+|^InvariantViolation)" % name, txt, re.S | re.M)
    body = m.group(1)
    out = {}
    for part in re.split(r"\n    /\\ ", "\n" + body)[1:]:
        k, _, v = part.partition(" = ")
        out[k.strip()] = " ".join(v.split())
    return out
s0, s1 = state("State0"), state("State1")
for k, v in s0.items(): print("S0", k, "=", v)
for k, v in s1.items():
    if s0.get(k) != v: print("S1", k, "=", v)
print(re.findall(r"\(\* State1 \[(.*?)\]", txt))
