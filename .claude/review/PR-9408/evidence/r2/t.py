import random,subprocess,operator,sys
from fractions import Fraction as F
random.seed(9408); ops=[operator.eq,operator.ne,operator.lt,operator.le,operator.gt,operator.ge]
M=10**38; cases=[]
def coef():
    t=random.randrange(6)
    if t==0: return random.randrange(10**40)
    if t==1: return random.choice([2**128,2**127,2**64,M,10**39,2**128*10,3*M])+random.randrange(-2,3)
    if t==2: return random.randrange(1,10)*10**random.randrange(0,40)+random.randrange(0,2)
    if t==3: return random.randrange(10**random.randrange(1,41))
    if t==4: return (10**random.randrange(1,41)-1)//random.choice([1,3,9])
    return random.randrange(0,3)
for i in range(400000):
    c=min(max(coef(),0),2**136-1); cases.append((c,random.choice([random.randrange(-40,130),random.randrange(0,45)]),random.randrange(2) if c else 0,random.randrange(39),random.randrange(6)))
out=subprocess.run([sys.argv[1]],input='\n'.join('%034x %d %d %d %d'%x for x in cases),capture_output=True,text=True,check=True).stdout.split('\n')
bad=n=0; kinds={}
for x,l in zip(cases,out):
    c,sc,neg,cs,op=x; rc,ka,ko,kn,hi,lo=l.split(); K=F(-c if neg else c)*F(10)**(cs-sc); q=K.numerator//K.denominator
    k=(int(hi,16)<<64|int(lo,16))*(-1 if kn=='1' else 1)
    kinds[(rc,ka)]=kinds.get((rc,ka),0)+1
    for col in {max(-M+1,min(M-1,y)) for y in (q-1,q,q+1,0,1,-1,M-1,1-M)}:
        n+=1; want=ops[op](col,K); got=None if rc!='0' else ka=='2' if ka!='0' else ops[int(ko)](col,k)
        if got!=want: bad+=1; bad<5 and print('BAD',x,l,col,want,got)
print('constants',len(cases),'comparisons',n,'bad',bad,'(rc,k_all)',kinds)
