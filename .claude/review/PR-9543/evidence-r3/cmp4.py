# Python: splits the marked csql output and plans into sections and compares them across hint and build
import re,sys
O=sys.argv[1]; B=['dev-release','prev-release','prev-debug','head-release','head-debug']
def clean(s):
    out=[]
    for l in s.split('\n'):
        l=re.sub(r'\(?\d+\.\d+ sec\)?','',l).strip()
        if not l or l.startswith("'@@") or re.match(r"^(=+$|=== <|Committed|Execute OK|@x +$|@y +$)",l): continue
        out.append(re.sub(r'INDEX_LS|/\*\+\s*\*/','',l))
    return out
def sec(p,pat=r"(?m)^ *'(@@\d+)[^\n]*'? *$"):
    t=open(p,errors='replace').read(); p=re.split(pat,t); d={}
    for i in range(1,len(p)-1,2): d[p[i]]=d.get(p[i],[])+clean(p[i+1])
    return d
def show(v): return ' | '.join(re.sub(r'\s+',',',x) for x in v if not re.search(r'rows? selected|^\S*===|^a |^max|^min|^count',x))
def loose(p,pat):
    t=open(p,errors='replace').read(); p=re.split(pat,t)
    return {p[i]:len(re.findall('loose index scan on prefix',p[i+1])) for i in range(1,len(p)-1,2)}
for f in 'owp':
    print('=====',f); base=sec(f'{O}/dev-release/{f}-U.txt')
    H={b:sec(f'{O}/{b}/{f}-H.txt') for b in B}; U={b:sec(f'{O}/{b}/{f}-U.txt') for b in B}
    P={b:loose(f'{O}/{b}/{f}.plan',r"(?m)^select '(@@\d+)") for b in B if b!='prev-debug'}
    for b in B: print(b,len(H[b]),'hint!=nohint',[k for k in H[b] if H[b][k]!=U[b].get(k)],'nohint!=dev',[k for k in U[b] if U[b][k]!=base[k]])
    for k in base:
        print(k,'loose dev/prev/head/headdbg',[P[b].get(k) for b in P]); 
        if f in 'wo': 
            for n,v in (('nohint',base[k]),('dev',H['dev-release'][k]),('prev',H['prev-release'][k]),('head',H['head-release'][k])): print('   ',n,show(v)[:150])
base=None
for b in B:
    t=open(f'{O}/{b}/matrix.txt',errors='replace').read()
    p=re.split(r"(?m)^ *'@@(\d+)([HU])' *\n(?!=)",t); d={}
    for i in range(1,len(p)-2,3): d[(int(p[i]),p[i+1])]=clean(p[i+2])
    n=sorted({k[0] for k in d}); bad=[i for i in n if d.get((i,'H'))!=d.get((i,'U'))]; base=base or d
    print('matrix',b,'pairs',len(n),'differ',len(bad),bad[:8],'nohint!=dev',sum(d[(i,'U')]!=base[(i,'U')] for i in n),'empty',[i for i in n if len(d[(i,'U')])<2][:9],'assert',t.count('ssert'))
L={b:loose(f'{O}/{b}/matrix.plan',r"(?m)^select '@@(\d+[HU])'") for b in B if b!='prev-debug'}
for b in L: print('loose sections',b,len(L[b]),sum(v>0 for v in L[b].values()),'lost against dev',len([k for k in L[b] if L['dev-release'][k]>L[b][k]]),'lost against prev',[k for k in L[b] if L['prev-release'][k]!=L[b][k]])
