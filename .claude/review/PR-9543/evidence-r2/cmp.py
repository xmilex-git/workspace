# Python: splits the marked output into query pairs and compares them
import re,sys
t=open(sys.argv[1],errors='replace').read()
p=re.split(r'(?m)^@@(\d+)([HU])\s*$',t); d={}
for i in range(1,len(p)-2,3): d[(int(p[i]),p[i+1])]=re.sub(r'In (the command from )?line \d+(, column \d+)?,?|INDEX_LS|/\*\+\s*\*/','',p[i+2]).split()
n=sorted({k[0] for k in d}); bad=[i for i in n if d.get((i,'H'))!=d.get((i,'U'))]
err=[i for i in n if 'ERROR:' in d.get((i,'U'),[])]
print(sys.argv[1],'pairs',len(n),'differ',len(bad),bad[:20],'errors',err,'assert',t.count('ssert'))
