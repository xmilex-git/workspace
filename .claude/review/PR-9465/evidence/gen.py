# python: builds the cross product of formats, values and types as one csql file
import itertools
o=[]
p=o.append
p("drop table if exists d,n,g,u;")
p("create table d(id int primary key, dt datetime, ts timestamp, da date, ti time, dtz datetimetz, dltz datetimeltz, tstz timestamptz, tsl timestampltz);")
D=["0001-01-01 00:00:00.000","0099-12-31 23:59:59.999","1582-10-15 12:00:00.001","1970-01-01 09:00:01.000","1999-12-31 23:59:59.999","2024-02-29 00:05:09.007","2024-03-10 02:30:00.000","2024-11-03 01:30:00.000","2038-01-19 03:14:07.000","9999-12-31 23:59:59.999"]
for i,x in enumerate(D):
    p(f"insert into d(id,dt,da,ti) values({i},datetime'{x}',date'{x[:10]}',time'{x[11:19]}');")
    p(f"update d set dtz=datetimetz'{x} +09:00' where id={i};"); p(f"update d set dltz=datetimeltz'{x}' where id={i};")
    p(f"update d set ts=timestamp'{x[:19]}' where id={i};"); p(f"update d set tstz=timestamptz'{x[:19]} +09:00' where id={i};"); p(f"update d set tsl=timestampltz'{x[:19]}' where id={i};")
p("insert into d(id) values(90);")
p("insert into d values(91,datetime'0000-00-00 00:00:00',timestamp'0000-00-00 00:00:00',date'0000-00-00',time'00:00:00',null,null,null,null);")
TC=["YYYY-MM-DD HH24:MI:SS","yyyymmdd","YyYy/mM/dD","YY","YYY","yyyy.mon.day","MONTH DY DAY","CC Q","HH12:MI AM","hh:mi pm","H:mi:ss a.m.","P.M. HH","SS.FF","ff","HH2","MMM","M","D","TZR","tzd tzh:tzm","TZ","T","", " ","YYYY\\\"한글\\\"MM","\\\"abc","YYYY년","DDD","DDAY","MONMM","MIMI","HH24MISSFF","DD-DD-DD","i","İ","MI İ"]
TC=[t.replace('\\"','"') for t in TC]
COL=["utf8_bin","utf8_en_ci","utf8_tr_cs","utf8_de_exp_ai_ci","iso88591_bin","euckr_bin"]
COLS=["dt","ts","da","ti","dtz","dltz","tstz","tsl"]
DF=["%Y-%m-%d","%H:%i:%s.%f","%T","%TZR","%TZD %TZH:%TZM","%%TZR","%TZ","%TX","%","%y%c%e%j","%W %M %D %a %b","%U %u %V %v %w %X %x","%r %p %l %k %I %h","","TZR","%tzr","%Y%TZH","x%","한글%Y%TZR","%T%Z%TZ"]
def emit(tz):
    p(f"set timezone '{tz}';")
    for c in COLS:
        for f in TC: p(f"select id, to_char({c}, '{f}') from d order by id;")
        for f in DF:
            p(f"select id, date_format({c}, '{f}') from d order by id;"); p(f"select id, time_format({c}, '{f}') from d order by id;")
for tz in ["Asia/Seoul","America/New_York","+14:00"]: emit(tz)
for z in ["America/New_York","+14:00","-12:00","Asia/Seoul"]:
 p(f"set timezone '{z}';")
 for c in ["dt","ts","dltz"]:
   for i in range(len(D)):
     for f in ["%Y","%H %TZR","%TZH","%f","%Y-%m-%d %T"]:   # one row at a time: an error of one row hides no other
         p(f"select date_format({c}, '{f}'), time_format({c}, '{f}') from d where id={i};")
for col in COL:
    cs="_"+col.split('_')[0]
    for f in ["YYYY-MM-DD","mOnth","","TZR","%Y %TZR","%M"]:
        for c in ["dt","dltz"]:
            p(f"select id, to_char({c}, {cs}'{f}' collate {col}), date_format({c}, {cs}'{f}' collate {col}) from d order by id;")
            p(f"select collation(to_char({c}, {cs}'{f}' collate {col})) from d where id=5;")
for f in TC:
    p(f"select to_char(datetime'2024-02-29 13:05:09.007','{f}'), to_char(null,'{f}');")
for s,f in [("20240229","YYYYMMDD"),("2024-02-29 PM 01:05","YYYY-MM-DD AM HH:MI"),("","YYYY"),("2024","yyy"),("29-feb-2024","DD-MON-YYYY"),("2024 january","yyyy MONTH"),("13:05:09","hh24:mi:ss"),("99","YY"),("2024-02-30","YYYY-MM-DD"),("2024-02-29 13:05:09.123 +09:00","YYYY-MM-DD HH24:MI:SS.FF TZH:TZM"),("2024-02-29 13:05:09.123 Asia/Seoul","YYYY-MM-DD HH24:MI:SS.FF TZR")]:
    for fn in ["to_date","to_time","to_datetime","to_timestamp","to_datetime_tz","to_timestamp_tz"]: p(f"select {fn}('{s}','{f}'); select {fn}(null,'{f}'); select {fn}('{s}',null);")
p("create table n(id int primary key, a numeric(38,10), b numeric(15,0), c numeric(5,5), d double, e int, f bigint, g numeric(38,0), m monetary);")
N=["0","1","-1","0.5","-0.5","0.00001","-0.00001","0.10000","10","100","999999","-999999","1234567.891","99999.99999","1000000000000"]
for i,x in enumerate(N):
    c = x if abs(float(x))<1 else "0"
    p(f"insert into n values({i},{x},{x},{c},{x},{int(float(x)) if abs(float(x))<2e9 else 0},{int(float(x))},{int(float(x))},{x});")
p("insert into n values(20,9999999999999999999999999999.9999999999,999999999999999,0.99999,1e300,2147483647,9223372036854775807,99999999999999999999999999999999999999,1e10);")
p("insert into n values(21,-9999999999999999999999999999.9999999999,-999999999999999,-0.99999,-1e-300,-2147483648,-9223372036854775808,-99999999999999999999999999999999999999,-1e10);")
p("insert into n(id) values(22);")
NF=["9","99,999","999,999.99","0000","0.0","S999","999S","C999,999","9.99EEEE","9.99eeee","9.9EeEe","EEEE","99EEE","","$999","₩999","999$","USD999","\\TL999","\\999","(999)","99,99,99","9.9.9","abc"]
for f in NF:
    for c in ["a","b","c","d","e","f","g","m"]: p(f"select id, to_char({c}, '{f}') from n order by id;")
    p(f"select to_char(-12.5,'{f}'), to_char(null,'{f}'), to_number('12','{f}');")
for v,f in [("$1,234.5","$9,999.9"),("USD12","C99"),("₩12","C99"),("1.2E+02","9.9EEEE"),("","99"),("$","C9"),("¥5","C9"),("원5","C9"),("TL5","C9"),("₺5","C9"),("€5","C9")]: p(f"select to_number('{v}','{f}');")
for c in ["a","b","c","g"]: p(f"select id, cast({c} as varchar), concat({c},''), format({c},0), format({c},3), format({c},10), length(cast({c} as varchar)) from n order by id;")
for c in ["d","e","f","m"]: p(f"select id, format({c},2), cast({c} as varchar) from n order by id;")
for s in range(-10,39,4): p(f"select cast(0 as numeric(38,{max(s,0)})), cast(-0.0 as numeric(38,{max(s,0)})), round(123456789.987654321,{s}), trunc(-123456789.987654321,{s});")
p("set system parameters 'oracle_compat_number_behavior=yes';")
for c in ["a","b","c","g"]: p(f"select id, cast({c} as varchar), format({c},3), to_char({c}) from n order by id;")
p("set system parameters 'oracle_compat_number_behavior=no';")
for v in ["63","64","65","100"]:
    p(f"set system parameters 'string_max_size_bytes={v}';")
    for k in [0,31,32,33,50]:
        p(f"select length(concat(repeat('a',{k}),repeat('b',{k}))), length(repeat('a',{k})||'한'), length(lpad('a',{2*k},'x')), length(replace(repeat('a',{k}),'a','bb')), length(repeat(b'1',{k})||repeat(b'1',{8*k}));")
        p(f"select length(concat(e, repeat('b',{k*2}))), length(cast(e as char(10))||repeat('c',{k*2})) from n where id<3 order by id;")
p("set system parameters 'string_max_size_bytes=1048576';")
p("select concat('',''), ''||'', concat(null,'a'), 'a'||null, concat('a ',cast('b' as char(5)),'|');")
# statements whose flags became bool
p("create table g(a int, b varchar(20), c int, index i(a desc, c)); insert into g select rownum%7, 'v'||(rownum%13), rownum from db_class x, db_class y limit 3000;")
for q in ["select a,count(*),sum(c) from g group by a order by a","select a,b,count(*) from g group by a,b with rollup order by 1,2,3","select a,count(distinct b) from g group by a with rollup order by 1,2","select a from g where a>0 group by a desc","select b,c from g order by b desc nulls first,c nulls last limit 20","select b,c from g order by b nulls last,c desc limit 5,7","select /*+ index_ss */ c from g where c between 5 and 9 order by c","select distinct a from g where a>=0 order by a","select a,c from g where a>2 order by a desc,c limit 9","select a,(select max(c) from g y where y.a=x.a) from g x where c<20 order by c","select x.c,y.c from g x left join g y on y.c=x.c+2990 where x.c<15 order by 1,2","select a,c,rank() over(partition by a order by c desc) r from g where c<40 order by 1,3","select max(c),min(c) from g where 1=0","select c from g where a in (3,1,5) and c<60 order by a desc,c limit 10","with recursive t(n) as (select 1 union all select n+1 from t where n<9) select sum(n) from t"]:
    p(q+";"); p(q.replace("select","select /*+ recompile parallel(4) */",1)+";" if "/*+" not in q and not q.startswith("with") else q+";")
p("create table u(k int primary key, v int unique, w varchar(9)); insert into u values(1,1,'a'),(2,2,'b'); insert into u values(1,9,'c') on duplicate key update w='odku'; replace into u values(2,7,'rep'); insert into u values(3,7,'x'); update /*+ no_logging */ u set v=v+10 order by k desc; merge into u using g on (u.k=g.c) when matched then update set u.w=g.b when not matched then insert values(g.c,g.c+100,'m'); select count(*),sum(k),sum(v),min(w),max(w) from u; delete from u where k>5; select * from u order by k;")
p("set trace on; select a,count(*) from g group by a; show trace;")
p("select to_char(sysdatetime,'YYYY')=to_char(sys_date,'yyyy'), abs(sysdatetime-to_datetime(to_char(sysdatetime,'YYYY-MM-DD HH24:MI:SS.FF'),'YYYY-MM-DD HH24:MI:SS.FF'))<1000, abs(unix_timestamp()-unix_timestamp(sysdatetime))<2;")
open("out/diff.sql","w").write("\n".join(o)+"\n"); print(len(o),"lines")
