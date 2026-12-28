# differential statements: a constant that fails or not, one prepared statement executed with both in turn
import sys
out=[]
def q(sql, sets):
    out.append("prepare q from '%s';" % sql.replace("'", "''"))
    for s in sets: out.append("execute q using %s;" % ", ".join(s))
    out.append("deallocate prepare q;")
V1=["0","20","0","null","7","0","-3"]
# (expression over INT, values): failing and good ones in turn
ES=[("1000 / ?",V1),("cast (? as int)",["'x'","50","'x'","null","'7'","99999999999"]),("? + 2147483647",["1","-2147483600","1","null","-2147483647"]),
    ("1000 / (cast (? as int) - 5)",["5","25","5","null","6"]),("mod (1000, ?) + 1 / ?",None)]
PR=["k = 5000 and i > {E}","i > {E} and k = 5000","k = 3 and i > {E}","i > {E}","{E} < i","k = 5000 and {E} < i","(n > 5 or i > {E}) and k = 5000",
    "k = 5000 or i > {E}","k >= 0 or i > {E}","i > {E} or k >= 0","k < 50 and (k = 3 or i > {E} or b < {E})","not (i > {E}) and k < 5","not (k < 90 or i > {E})",
    "i > {E} and b > {E}","i between {E} and {E} + 3","i in ({E}, 5) and k = 5","i <> {E} and i is null","k = 5000 and b = {E}","k = 5000 and n >= {E}","k < 9 and d < {E}",
    "(i = {E} or i = 5) and k < 9","((k = 3 and i > {E}) or (k = 4 and b > {E})) and id < 9000","i is not null and i > {E} and n < 100 and k = 5000",
    "k = 5000 and i > {E} and s like 's00%'","s > 's0990' and (i > {E} or s = 's0995')","i <=> {E}","nvl (i, 0) > {E} and k = 5000","i > {E} and k = b","id > 39000 and (k = 5000 or (i > {E} and n > 1))"]
for tb in ("t","tnull","tempty"):
    for e,vals in ES:
        if vals is None: continue
        for p in PR:
            n=p.count("{E}"); w=p.replace("{E}",e)
            q("select count (*), sum (id), min (i), max (b) from %s where %s"%(tb,w),[[v]*n for v in vals])
# two failing terms: which error comes first; one fails and one does not
for w in ("i > 1000 / ? and b > cast (? as int)","b > cast (? as int) and i > 1000 / ?","k = 5000 and i > 1000 / ? and b > cast (? as int)","(k = 5000 or i > 1000 / ?) and (k = 5001 or b > cast (? as int))","i > 1000 / ? or b > cast (? as int)","(i > 1000 / ? or b > cast (? as int)) and k = 5000"):
    c=w.index("cast") < w.index("1000")
    s=[("0","'x'"),("20","'x'"),("0","'5'"),("20","'5'"),("0","'x'")]
    for tb in ("t","tnull","tempty"): q("select count (*), sum (id) from %s where %s"%(tb,w),[[b,a] if c else [a,b] for a,b in s])
# the constant in the block's programs, and the consumers of the batch
S2=[["0","0"],["20","20"],["0","0"],["null","null"],["7","7"],["0","0"]]
for sel in ("sum (i - 1000 / ?), count (*), max (b)","sum (b + 1000 / ?)","max (1000 / ?)","avg (d * (1000 / ?))"):
    for w in ("k = 5000 and i > 1000 / ?","k = 3 and i > 1000 / ?","(k = 5000 or i > 1000 / ?)","i > 1000 / ? and k < 5000 and i is null"):
        for tb in ("t","tnull","tempty"): q("select %s from %s where %s"%(sel,tb,w),S2)
for w in ("k = 5000 and i > 1000 / ?","k = 3 and i > 1000 / ?","(n > 5 or i > 1000 / ?) and k < 4","k >= 0 or i > 1000 / ?"):
    for tb in ("t","tnull","tempty"):
        S=[[v] for v in V1]
        q("select id, i, b from %s where %s limit 5"%(tb,w),S); q("select id, i + 1, s from %s where %s and id <= 150"%(tb,"("+w+")"),S)
        q("select id, i - 1000 / ? from %s where (%s) and id <= 150"%(tb,w),S2)
        q("select k, count (*), sum (i) from %s where %s group by k order by k limit 7"%(tb,w),S)
        q("select k, sum (i - 1000 / ?) from %s where %s group by k order by k limit 7"%(tb,w),S2)
        q("select id from %s where (%s) and rownum <= 3"%(tb,w),S); q("select id, i from %s where %s order by i desc, id limit 3"%(tb,w),S)
        q("select count (*) from u where exists (select 1 from %s where %s)"%(tb,w),S)
        q("select u.a, (select count (*) from %s x where x.k = u.a and (%s)) from u order by 1"%(tb,w),S)
        q("select u.a, (select max (id) from %s where i > u.a and (%s)) from u order by 1"%(tb,w),S)
        q("select /*+ ordered use_nl (x) */ count (*), sum (x.id) from u, %s x where x.k = u.a + 0 and (%s)"%(tb,w),S)
        q("select /*+ use_hash */ count (*), sum (x.id) from u, %s x where x.k = u.a and (%s)"%(tb,w),S)
        q("select /*+ use_hash */ count (*), sum (y.id) from (select * from %s where %s) x, t y where x.id = y.id and y.i > 1000 / ?"%(tb,w),S2)
        q("select count (*), sum (id) from %s where (%s) or i = (select max (a) from u)"%(tb,w),S)
        q("select count (*), sum (id) from %s where (%s) and i > (select min (a) from u)"%(tb,w),S)
        q("select count (*), sum (id) from tpart where %s"%w,S)
        q("update u set a = a + 0 where a in (select k from %s where %s)"%(tb,w),S)
    q("update t set pad = pad where (%s) and id < 2000"%w,[["0"],["20"],["0"]]); q("delete from tdel where %s"%w,[["0"],["1"],["0"]])
q("select count (*), sum (id) from t where k = 5000 and n > 1.0 / ?",[["0"],["2"],["0"],["null"]]); q("select count (*), sum (id) from t where (k = 5 or n > ? / 0.0)",[["1"],["null"],["1"]])
q("select count (*), sum (id) from t where k = 5000 and dt > date '2024-01-01' + 1000 / ?",[["0"],["2"],["0"],["null"]]); q("select count (*) from t where k = 5000 and s = cast (1000 / ? as varchar)",[["0"],["2"],["0"]])
q("select count (*) from t where s like ? escape ? and k = 5000",[["'s0%'","'xx'"],["'s0%'","'\\'"],["'s0%'","'xx'"]])
q("select count (*) from t where (s like ? or i > 1000 / ?) and k = 5000",[["'s0%'","0"],["'s0%'","20"],["null","0"]])
q("with recursive c (n) as (select 1 union all select n + 1 from c where n < 4) select c.n, (select count (*) from t where k = c.n and i > 1000 / ?) from c",[["20"],["0"],["7"]])
q("select count (*) from t where k = 5000 + ? and i > 1000 / ?",[["0","0"],["-4997","20"],["-4997","0"],["0","0"]])
out+= ["select count (*), sum (k), sum (i) from t;","select count (*) from tdel;"]
print("\n".join(out)); print(sum(o.startswith("execute") for o in out), file=sys.stderr)
