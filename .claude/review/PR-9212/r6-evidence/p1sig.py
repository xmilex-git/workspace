# python: simulate candidate output orders of probe P1 to identify which side drives the hash join
import hashlib
N=20000
a={i:(i*7919)%100003 for i in range(1,N+1)}
b={i:hashlib.md5(str(i).encode()).hexdigest() for i in range(1,N+1)}
X=sorted([i for i in range(1,5001)], key=lambda i:(a[i],i))
Y=sorted(range(1,N+1), key=lambda i:(b[i],i))
def sig(rows):
    return sum(k*xa for k,(xa,yid) in enumerate(rows,1)), sum(k*yid for k,(xa,yid) in enumerate(rows,1)), len(rows)
ym={}
for j in Y: ym.setdefault(j//4,[]).append(j)
xm={}
for i in X: xm.setdefault(i//4,[]).append(i)
# x probe-major, y in z(b) order within
r=[(a[i],j) for i in X for j in ym.get(i//4,[])]; print('xprobe,y in b order',sig(r))
r=[(a[i],j) for i in X for j in reversed(ym.get(i//4,[]))]; print('xprobe,y rev b',sig(r))
r=[(a[i],j) for i in X for j in sorted(ym.get(i//4,[]))]; print('xprobe,y id asc',sig(r))
# y probe-major in b order, x in x order within
r=[(a[i],j) for j in Y for i in xm.get(j//4,[])]; print('yprobe,x in xorder',sig(r))
r=[(a[i],j) for j in Y for i in reversed(xm.get(j//4,[]))]; print('yprobe,x rev',sig(r))
r=[(a[i],j) for j in Y for i in sorted(xm.get(j//4,[]))]; print('yprobe,x id asc',sig(r))
