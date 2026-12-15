# inlist-sql.py <schema|queries|plans>: the SQL of inlist-compare.sh (#731): IN-list predicates whose XASL shape the
# fix changes (a range list becomes an OR tree), each with an ORDER BY or an aggregate so that two builds print the
# same text for the same result.
import sys

def lst(vals):
    return ",".join(vals)

def ints(n, start=0, step=1):
    return [str(start + i * step) for i in range(n)]

schema = """
create table t (id int primary key, i int, j int, n int, s varchar(20) collate utf8_en_ci, b varchar(20) collate utf8_bin,
                d date, dt datetime, f double);
create index t_j on t (j);
create index t_s on t (s);
create index t_ij on t (i, j);
insert into t select rownum, mod(rownum, 97), mod(rownum * 7, 113),
  case when mod(rownum, 5) = 0 then null else mod(rownum, 13) end,
  case mod(rownum, 4) when 0 then 'a' || mod(rownum, 50) when 1 then 'A' || mod(rownum, 50) when 2 then 'b' || mod(rownum, 30) else null end,
  case mod(rownum, 3) when 0 then 'x' || mod(rownum, 40) when 1 then 'X' || mod(rownum, 40) else 'y' || mod(rownum, 20) end,
  date'2020-01-01' + mod(rownum, 400), datetime'2020-01-01 00:00:00' + mod(rownum, 300) * 3600000,
  mod(rownum, 31) / 4.0
  from db_class a, db_class b, db_class c limit 3000;
create table p (id int, k int) partition by hash (k) partitions 4;
insert into p select rownum, mod(rownum, 50) from db_class a, db_class b limit 2000;
create table r (id int, k int) partition by range (k) (partition p0 values less than (10), partition p1 values less than (20),
  partition p2 values less than maxvalue);
insert into r select rownum, mod(rownum, 30) from db_class a, db_class b limit 2000;
update statistics on all classes;
"""

q = []
def add(sql):
    q.append(sql)

# short and long lists on a non-indexed, an indexed and the primary key column
for col in ("i", "j", "id"):
    add(f"select count(*), sum({col}) from t where {col} in (1, 2, 3)")
    add(f"select id from t where {col} in (5, 1, 9, 2) order by id")
    add(f"select count(*), sum(id) from t where {col} in ({lst(ints(500, 1, 3))})")
    add(f"select count(*), sum(id) from t where {col} in ({lst(ints(5000, -100))})")
    add(f"select count(*), sum(id) from t where {col} not in (1, 2, 3)")
    add(f"select count(*), sum(id) from t where {col} not in ({lst(ints(500, 1, 3))})")
# NULL in the list and in the column
add("select count(*), sum(id) from t where i in (1, null, 3)")
add("select count(*) from t where i not in (1, null, 3)")
add("select count(*), sum(id) from t where n in (1, 2, null)")
add("select count(*), sum(id) from t where n not in (1, 2)")
add(f"select count(*), sum(id) from t where n in ({lst(ints(10))}, null)")
add("select count(*) from t where n in (null)")
add("select id, n in (1, 2, 3), n not in (4, 5) from t where id <= 20 order by id")
add(f"select count(*) from t where (n in ({lst(ints(7))})) is null")
# strings: a case-insensitive and a binary collation, a collation set on the operand, long lists
add("select count(*), sum(id) from t where s in ('a1', 'A2', 'b3')")
add("select count(*), sum(id) from t where b in ('x1', 'X2', 'y3')")
add("select count(*), sum(id) from t where s collate utf8_bin in ('a1', 'A2', 'b3')")
add("select count(*), sum(id) from t where b collate utf8_en_ci in ('x1', 'X2', 'y3')")
add(f"select count(*), sum(id) from t where s in ({lst(repr('a' + str(k)) for k in range(0, 60, 2))})")
add(f"select count(*), sum(id) from t where b not in ({lst(repr('X' + str(k)) for k in range(40))})")
add("select s, count(*) from t where s in ('a1', 'A1', 'b1', 'B1') group by s order by s")
# dates and datetimes, also with strings coerced to the column's type
add("select count(*), sum(id) from t where d in (date'2020-01-02', date'2020-02-01', date'2020-12-31')")
add("select count(*), sum(id) from t where d in ('2020-01-02', '2020-02-01')")
add(f"select count(*), sum(id) from t where d in ({lst(chr(39) + '2020-%02d-%02d' % (m, dd) + chr(39) for m in range(1, 13) for dd in (1, 15, 28))})")
add("select count(*), sum(id) from t where dt in (datetime'2020-01-01 05:00:00', datetime'2020-01-03 01:00:00')")
add("select count(*), sum(id) from t where f in (0.25, 1.5, 7, 7.75)")
# multi-column IN
add("select count(*), sum(id) from t where (i, j) in ((1, 7), (2, 14), (3, 21))")
add(f"select count(*), sum(id) from t where (i, j) in ({lst('(%d, %d)' % (k % 97, k * 7 % 113) for k in range(1, 400))})")
add("select count(*), sum(id) from t where (i, n) in ((1, 1), (2, null), (5, 5))")
add("select count(*), sum(id) from t where (i, j) not in ((1, 7), (2, 14))")
# IN with other OR and AND terms, and ranges on the same column merged with the list
add("select count(*), sum(id) from t where i in (1, 2, 3) or j = 5")
add("select count(*), sum(id) from t where i in (1, 2, 3) or i between 10 and 20")
add("select count(*), sum(id) from t where id in (1, 2, 3) or id between 100 and 120 or id > 2990")
add("select count(*), sum(id) from t where id between 1 and 5 or id between 10 and 15 or id in (20, 30, 40) or id >= 2995")
add("select count(*), sum(id) from t where (i in (1, 2, 3) or s in ('a1', 'b2')) and j > 3")
add("select count(*), sum(id) from t where i in (1, 2, 3) and j in (7, 14, 21, 28)")
add("select count(*), sum(id) from t where not (i in (1, 2, 3) or j in (4, 5))")
add("select count(*), sum(id) from t where i not between 10 and 90 or i in (50, 51)")
add(f"select count(*), sum(id) from t where id in ({lst(ints(300, 1, 7))}) or id between 1000 and 1100 or j in ({lst(ints(40))})")
add("select count(*), sum(id) from t where i + 0 in (1, 2, 3)")
add("select count(*), sum(id) from t where 5 in (i, j, n)")
add("select count(*), sum(id) from t where i in (j, n, 3)")
# subqueries and joins
add("select count(*) from t a where a.i in (select j from t b where b.id in (1, 2, 3, 4, 5))")
add("select count(*) from t a where exists (select 1 from t b where b.id = a.j and b.i in (1, 2, 3))")
add("select count(*), sum(a.id) from t a, t b where a.id = b.j and b.i in (1, 2, 3, 4) and a.n in (1, 2)")
add("select a.id, (select count(*) from t b where b.i in (a.id, a.id + 1, 3)) from t a where a.id <= 10 order by 1")
# partitions: pruning reads the predicate
add("select count(*), sum(id) from p where k in (1, 2, 3)")
add(f"select count(*), sum(id) from p where k in ({lst(ints(30, 0, 2))})")
add("select count(*), sum(id) from p where k not in (1, 2, 3)")
add("select count(*), sum(id) from r where k in (1, 15, 25)")
add("select count(*), sum(id) from r where k in (1, 2) or k between 21 and 22")
add(f"select count(*), sum(id) from r where k in ({lst(ints(12, 0, 2))})")
# a prepared statement with host variables in the list
add("prepare st from 'select count(*), sum(id) from t where i in (?, ?, ?, ?) or j in (?, ?)'")
add("execute st using 1, 2, 3, 4, 5, 6")
add("execute st using 10, null, 12, 13, 14, 15")
add("deallocate prepare st")

# the statements that must use an index scan
plans = [
    "select count(*) from t where id in (1, 2, 3, 4, 5)",
    f"select count(*) from t where id in ({lst(ints(200, 1, 3))})",
    "select count(*) from t where j in (5, 6, 7, 8)",
    "select count(*) from t where id between 1 and 5 or id between 10 and 15 or id in (20, 30, 40)",
    "select count(*) from t where s in ('a1', 'A2', 'b3', 'b4')",
    "select count(*) from t where (i, j) in ((1, 7), (2, 14), (3, 21), (4, 28))",
]

part = sys.argv[1]
if part == "schema":
    print(schema)
elif part == "queries":
    print("\n".join(s + ";" for s in q))
elif part == "plans":
    print(";plan simple")
    print("\n".join(s + ";" for s in plans))
