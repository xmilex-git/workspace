# Python: builds the hinted/unhinted query pairs of the review matrix (JSON-free text, many products)
import itertools
q=[]
aggs=["count(*)","count(1)","count(b)","sum(b)","avg(b)","stddev(b)","min(b), max(b)","count(distinct b)","sum(distinct b)","sum(1)","count(*), min(b)","median(b)"]
sub={"corr":"(select w from k where v=T.a)","corragg":"(select count(*) from k where v<=T.a)","ana":"row_number() over (order by a)","none":"0"}
pred=["a in (1,2)","a>=1","a=1 and b>=3","a>0 and b in (1,2,3)"]
for t in ("t","td","p"):
  for (sn,s),g,p in itertools.product(sub.items(),aggs,pred):
    s2=s.replace("T.",t+".")
    q.append((f"G-{t}-{sn}",f"select %s a, {s2} m, {g} from {t} where {p} group by a order by a"))
  for g,p in itertools.product(aggs,pred):
    q.append((f"L-{t}",f"select %s {g} from {t} where {p} limit 1"))
    q.append((f"N-{t}",f"select %s {g} from {t} where {p}"))
e=[("X-having","select %s a, (select w from k where v=t.a) m from t where a>=1 group by a having count(*)>500 order by a"),
("X-having-limit","select %s min(b) from t where a in (1,2) having count(*)>500 limit 1"),
("X-rollup","select %s a, b, (select w from k where v=t.a) m, count(*) from t where a in (1,2) group by a, b with rollup"),
("X-distinct","select %s distinct (select w from k where v=t.a) m, count(*) from t where a>=1 group by a order by 1"),
("X-derived","select * from (select %s a, (select w from k where v=t.a) m, count(*) c from t where a in (1,2) group by a) d order by a"),
("X-cte","with d as (select %s a, (select w from k where v=t.a) m, count(*) c from t where a in (1,2) group by a) select * from d order by a"),
("X-exists","select v from k where exists (select %s count(*) from t where t.a=k.v limit 1) order by v"),
("X-scalar-limit","select v, (select %s count(*) from t where t.a=k.v limit 1) c from k order by v"),
("X-join","select %s t.a, (select max(w) from k where v=t.a) m, count(*) from t, k k2 where t.a=k2.v group by t.a order by t.a"),
("X-orderby-limit","select %s a, count(*) c, (select w from k where v=t.a) m from t where a>=1 group by a order by c desc, a limit 2"),
("X-union","(select %s count(*) c from t where a=1 limit 1) union all (select 5 c from k limit 1) order by 1"),
("X-gconcat","select %s a, (select w from k where v=t.a) m, char_length(group_concat(b)) from t where a in (1,2) group by a order by a"),
("X-view","select %s a, c, s from va order by a"),
("X-view-limit","select %s sum(c) from va limit 1"),
("X-ana-agg","select %s a, sum(count(*)) over (order by a) r from t where a in (1,2) group by a order by a"),
("X-var-limit","select %s max(@x := ifnull(@x,0)+1+0*b) from t where a in (1,2) limit 1"),
("X-var","select %s max(@y := ifnull(@y,0)+1+0*b) from t where a in (1,2)"),
("X-orderby-agg","select %s a, (select w from k where v=t.a) m from t where a>=1 group by a order by count(*), a"),
("X-corr-sum-outer","select %s a, (select sum(t.b) from k where v=1) m from t where a in (1,2) group by a order by a"),
]
q+=e
H="/*+ INDEX_LS */"
f=open("src/matrix.sql","w"); m=open("out/index.txt","w")
for i,(n,s) in enumerate(q):
  m.write(f"{i}\t{n}\t{s}\n")
  for tag,h in (("H",H),("U","")):
    f.write(f"select '@@{i}{tag}';\n{s.replace('%s',h)};\n")
f.write("drop variable @x, @y;\n"); print(len(q))
