# python: TIME and string inputs of TIME_FORMAT () / DATE_FORMAT (), each row alone, so that an error of one row hides no other
import sys
o=[]; p=o.append
S=["00:00:00","23:59:59","13:05:09","01:02:03 PM","2024-02-29 13:05:09","2024-02-29 13:05:09.123","2024-02-29 13:05:09 +09:00","2024-02-29 13:05:09 Asia/Seoul","2024-03-10 02:30:00","2024-03-10 02:30:00 America/New_York","13:05:09 +09:00","25:00:00","abc",""," ","2024-02-29","13:05","0000-00-00 00:00:00","9999-12-31 23:59:59"]
F=["%H:%i:%s","%T","%r %p","%h %I %l %k","%f","%","%%","%%TZR","%T%TZR","%TZR","%TZD","%TZH","%TZH:%TZM","%TZ","%TZX","%tzr","%T%Z%TZ","TZR","","한글%TZH","%H%","%H %T","%Y-%m-%d","%Y %TZR"]
p("drop table if exists s2,f2;"); p("create table s2(id int primary key, v varchar(60), c char(40), t time); create table f2(id int primary key, f varchar(40));")
for i,x in enumerate(S): p(f"insert into s2(id,v,c) values({i},'{x}','{x}');")
for i,x in enumerate(["00:00:00","02:30:00","13:05:09","23:59:59"]): p(f"insert into s2(id,t) values({50+i},time'{x}');")
p("insert into s2(id) values(90);")
for i,x in enumerate(F): p(f"insert into f2 values({i},'{x}');")
p("insert into f2 values(90,null);")
for z in ["Asia/Seoul","America/New_York","-12:00"]:
    p(f"set timezone '{z}';")
    for f in F:
        for i in range(len(S)): p(f"select {i}, time_format(v,'{f}'), time_format(c,'{f}') from s2 where id={i};"); p(f"select {i}, date_format(v,'{f}') from s2 where id={i};")
        for i in (50,51,52,53,90): p(f"select {i}, time_format(t,'{f}'), time_format(v,'{f}') from s2 where id={i};")
    p("select s2.id, f2.id, time_format(t, f) from s2, f2 where s2.id between 50 and 90 and f2.id not in (99) order by 1,2;")
    for j in list(range(len(F)))+[90]: p(f"select s2.id, time_format(v, f), time_format(t, f) from s2, f2 where s2.id in (0,2,4,6,50,51,53,90) and f2.id={j} order by 1;")
    p("prepare q from 'select time_format(?, ?)';")
    for x in ("time'13:05:09'","'13:05:09'","'2024-02-29 13:05:09 +09:00'","null"):
        for f in ("%T","%TZR","%H %TZH"): p(f"execute q using {x}, '{f}';")
open(sys.argv[1],"w").write("\n".join(o)+"\n"); print(len(o),"lines")
