# python: medians of the perf rows
import statistics as st,collections
d=collections.defaultdict(lambda: collections.defaultdict(list))
for l in open('/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/out/perf.tsv'):
    a,n,t,i,c,e=l.rstrip('\n').split('\t'); d[n][a].append((float(t),float(i)/1e6,float(c)/1e6,int(e)))
print(f"{'query':12}{'base ms (min-max)':>26}{'head ms (min-max)':>26}{'ms%':>8}{'instr%':>8}{'cyc%':>8} n err")
for n,x in d.items():
    b,h=x['base-release'],x['head-release']; m=lambda v,k: st.median(r[k] for r in v); f=lambda v:f"{m(v,0):.0f} ({min(r[0] for r in v):.0f}-{max(r[0] for r in v):.0f})"
    pc=lambda k:100*(m(h,k)/m(b,k)-1)
    print(f"{n:12}{f(b):>26}{f(h):>26}{pc(0):8.1f}{pc(1):8.1f}{pc(2):8.1f} {len(b)}/{len(h)} {sum(r[3] for r in b+h)}")
