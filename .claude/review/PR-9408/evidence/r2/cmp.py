import re,sys
def norm(t):
    t=t.strip().strip("'"); 
    if t.lower()=='null': return 'null'
    try: return repr(float(t))
    except ValueError: return t
def ans(p):
    out=[]
    for b in re.split(r'^=+\n',open(p,encoding='utf-8').read(),flags=re.M)[1:]:
        L=[l for l in b.split('\n') if l.strip()]
        if not L or re.fullmatch(r'-?\d+',L[0].strip()) and len(L)==1: continue
        if re.match(r'Error:',L[0]): out.append('ERR'); continue
        if 'Case ' in b: out.append('CASE '+re.search(r'Case (\d+)',b).group(1)); continue
        out.append([[norm(x) for x in re.split(r'\s{2,}|\t',l.strip())] for l in L[1:]])
    return out
def cs(p):
    out=[]; t=open(p,encoding='utf-8').read()
    for m in re.finditer(r'^ERROR:[^\n]*|=== <Result of (?:SELECT|EVALUATE) Command in Line \d+> ===\n(.*?)(?=^\d+ rows? selected|^There are no results|^Execute OK)',t,flags=re.M|re.S):
        if m.group(0).startswith('ERROR'): out.append('ERR'); continue
        L=[l for l in m.group(1).split('\n') if l.strip()]
        i=[k for k,l in enumerate(L) if re.fullmatch(r'=+',l.strip())]
        if not i: out.append([]); continue
        i=i[0]
        rows=L[i+1:]
        c=re.search(r'Case (\d+)',m.group(1))
        out.append('CASE '+c.group(1) if c else [[norm(x) for x in l.split()] for l in rows])
    return out
a,b=ans(sys.argv[1]),cs(sys.argv[2])
i=a.index('CASE 14'); j=b.index('CASE 14')
print('answer blocks',len(a),'run blocks',len(b),'case14',len(a)-i,len(b)-j)
A,B=[x for x in a[i:]],[x for x in b[j:]]
print('case14 differing',sum(x!=y for x,y in zip(A,B)),[ (x,y) for x,y in zip(A,B) if x!=y][:4]); print('all differing',sum(x!=y for x,y in zip(a,b)),[(k,x,y) for k,(x,y) in enumerate(zip(a,b)) if x!=y][:4])
