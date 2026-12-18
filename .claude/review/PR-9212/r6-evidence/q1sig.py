# python: expected probe-order signature of probe Q1 (x of 20000 rows probes, y = ids <= 5000 in md5 order builds)
import hashlib
N=20000
a={i:(i*7919)%100003 for i in range(1,N+1)}
b={i:hashlib.md5(str(i).encode()).hexdigest() for i in range(1,N+1)}
X=sorted(range(1,N+1), key=lambda i:(a[i],i))
Y=sorted(range(1,5001), key=lambda i:(b[i],i))
ym={}
for j in Y: ym.setdefault(j//4,[]).append(j)
for name,f in (('y in b order',lambda l:l),('y rev',lambda l:list(reversed(l))),('y id asc',sorted)):
    r=[(a[i],j) for i in X for j in f(ym.get(i//4,[]))]
    print('xprobe,',name, sum(k*xa for k,(xa,_) in enumerate(r,1)), sum(k*yid for k,(_,yid) in enumerate(r,1)), len(r))
