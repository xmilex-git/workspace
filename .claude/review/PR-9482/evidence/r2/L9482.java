import java.sql.*;
import java.util.*;
public class L9482 {
  static final String SUB = "(select max(x) from p where k = 3)";
  // name, extra setup (;-separated by |), prepared SQL, params, reset (|), check
  static String[][] C = {
   {"odku_sub", "", "insert into t (id, v) values (?, 1) on duplicate key update v = "+SUB, "1", "", "select id, v from t order by id"},
   {"merge_ins_sub", "", "merge into t using src on (t.id = src.id) when matched then update set t.v = src.v when not matched then insert values (src.id, "+SUB+")", "", "delete from t where id = 9", "select id, v from t order by id"},
   {"merge_upd_sub", "", "merge into t using src on (t.id = src.id) when matched then update set t.v = "+SUB+" when not matched then insert values (src.id, src.v)", "", "delete from t where id = 9", "select id, v from t order by id"},
   {"merge_insonly_sub", "", "merge into t using src on (t.id = src.id) when not matched then insert values (src.id, "+SUB+")", "", "delete from t where id = 9", "select id, v from t order by id"},
   {"merge_src_part", "", "merge into t using p on (t.id = p.k) when matched then update set t.v = p.x when not matched then insert values (p.k, p.x)", "", "delete from t where id > 1", "select id, v from t order by id"},
   {"merge_into_part", "", "merge into p using src on (p.k = src.id) when matched then update set p.x = src.v when not matched then insert values (src.id, src.v)", "", "", "select k, x from p order by k, x"},
   {"upd_set_sub", "", "update t set v = "+SUB+" where id = ?", "1", "", "select id, v from t order by id"},
   {"upd_where_sub", "", "update t set v = v + 1 where id < "+SUB, "", "", "select id, v from t order by id"},
   {"del_where_sub", "", "delete from t where id < "+SUB+" and id = ?", "1", "insert into t values (1, 1)", "select id, v from t order by id"},
   {"replace_sub", "", "replace into t (id, v) values (?, "+SUB+")", "1", "", "select id, v from t order by id"},
   {"replace_part", "", "replace into pk (k, x) values (?, 7)", "3", "", "select k, x from pk order by k"},
   {"ins_val_sub", "", "insert into n (id, v) values (?, "+SUB+")", "1", "", "select count(*), min(v), max(v) from n"},
   {"odku_join_forrow", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select /*+ ordered use_nl */ max(p.x) from drv, p where p.k = drv.id)", "1", "", "select id, v from t order by id"},
   {"odku_agg_hier", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select max(k) from pi)", "1", "", "select id, v from t order by id"},
   {"sel_agg_hier", "", "select max(k), min(k), count(*) from pi where 1 = ?", "1", "", null},
   {"sel_agg_plain", "", "select max(k) from pi", "", "", null},
   {"odku_scan", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select max(x) from pi)", "1", "", "select id, v from t order by id"},
   {"merge_agg_hier", "", "merge into t using src on (t.id = src.id) when matched then update set t.v = src.v when not matched then insert values (src.id, (select max(k) from pi))", "", "delete from t where id = 9", "select id, v from t order by id"},
   {"odku_view", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select max(x) from vp where k = 3)", "1", "", "select id, v from t order by id"},
   {"odku_cte", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (with c as (select x from p where k = 3) select max(x) from c)", "1", "", "select id, v from t order by id"},
   {"odku_exists", "", "insert into t (id, v) values (?, 1) on duplicate key update v = if (exists (select 1 from p where k = 3), 77, 0)", "1", "", "select id, v from t order by id"},
   {"odku_union", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select max(x) from (select x from p where k = 3 union all select x from p where k = 4) u)", "1", "", "select id, v from t order by id"},
   {"odku_target_part", "", "insert into pk (k, x) values (?, 1) on duplicate key update x = "+SUB, "3", "", "select k, x from pk order by k"},
   {"odku_plfunc", "", "insert into t (id, v) values (?, 1) on duplicate key update v = f_p(3)", "1", "", "select id, v from t order by id"},
   {"sel_plfunc", "", "select f_p(?) from db_root", "3", "", null},
   {"trig_ins", "", "insert into tg (id) values (?)", "1", "", "select count(*), min(v), max(v) from lg"},
   {"sel_scalar", "", "select id, "+SUB+" from t where id = ?", "1", "", null},
   {"sel_cte", "", "with c as (select x from p where k = ?) select max(x) from c", "3", "", null},
   {"sel_view", "", "select max(x) from vp where k = ?", "3", "", null},
   {"sel_exists", "", "select id from t where exists (select 1 from p where p.k = t.id + ?)", "2", "", null},
   {"sel_path", "", "select h.r.x from h where h.id = ?", "1", "", null},
   {"sel_path_where", "", "select h.id from h where h.r.k = ?", "3", "", null},
   {"odku_path", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select max(h.r.x) from h)", "1", "", "select id, v from t order by id"},
   {"nested_ins", "", "insert into h (id, r) values (?, insert into po (k, x) values (5, 50))", "2", "", "select count(*) from po"},
   {"incr", "", "select incr(x) from po where k = ?", "3", "", null},
   {"for_update", "", "select x from p where k = ? for update", "3", "", null},
   {"connect_by", "", "select max(x) from p start with k = ? connect by prior x = k", "3", "", null},
   {"set_default_sub", "", "insert into t (id, v) values (?, 1) on duplicate key update v = (select count(*) from p where k in (select k from p where k = 3))", "1", "", "select id, v from t order by id"},
   {"merge_del", "", "merge into t using src on (t.id = src.id) when matched then update set t.v = 3 delete where t.v = "+SUB+" when not matched then insert values (src.id, src.v)", "", "delete from t where id = 9", "select id, v from t order by id"},
   {"merge_insert_where", "", "merge into t using src on (t.id = src.id) when matched then update set t.v = 3 when not matched then insert values (src.id, src.v) where src.v < "+SUB, "", "delete from t where id = 9", "select id, v from t order by id"},
   {"ins_part_values", "", "insert into p (k, x) values (?, 1)", "8", "", "select count(*) from p"},
  };
  static String[] SETUP = {
   "drop view if exists vp", "drop table if exists h, t, p, pk, po, pi, src, n, drv, tg, lg",
   "create table t (id int primary key, v int)", "insert into t values (1, 1)",
   "create table p (k int, x int) partition by hash (k) partitions 4", "insert into p values (3, 30), (4, 40)",
   "create table pk (k int primary key, x int) partition by hash (k) partitions 4", "insert into pk values (3, 30)",
   "create table pi (k int, x int) partition by hash (k) partitions 4", "create index ix_pi on pi (k)", "insert into pi values (3, 30), (4, 40)",
   "create table po (k int, x int) dont_reuse_oid partition by hash (k) partitions 4", "insert into po values (3, 30)",
   "create table h (id int, r po)", "insert into h select 1, po from po where k = 3",
   "create table src (id int primary key, v int)", "insert into src values (1, 5), (9, 9)",
   "create table n (id int, v int)", "create table drv (id int)", "insert into drv values (3), (4)",
   "create table tg (id int)", "create table lg (v int)",
   "create trigger tr9482 after insert on tg execute insert into lg select max(x) from p where k = 3",
   "create view vp as select k, x from p",
   "create or replace function f_p (a int) return int as r int; begin select max(x) into r from p where k = a; return r; end;"
  };
  static String[] RESET = {
   "delete from h", "delete from t", "delete from p", "delete from pk", "delete from pi", "delete from po", "delete from src", "delete from n", "delete from lg", "delete from tg",
   "insert into t values (1, 1)", "insert into p values (3, 30), (4, 40)", "insert into pk values (3, 30)", "insert into pi values (3, 30), (4, 40)", "insert into po values (3, 30)",
   "insert into h select 1, po from po where k = 3", "insert into src values (1, 5), (9, 9)"
  };
  static List<String> tabs(String[] c) {
    String q = " " + c[2].replaceAll("[^a-z_]", " ") + " "; List<String> l = new ArrayList<String>();
    if (q.contains(" p ") || q.contains(" vp ") || q.contains(" f_p ") || q.contains(" tg ")) l.add("p");
    if (q.contains(" pk ")) l.add("pk"); if (q.contains(" pi ")) l.add("pi"); if (q.contains(" h ") || q.contains(" po ")) l.add("po");
    return l;
  }
  static String pid(String label) throws Exception {
    Process p = new ProcessBuilder("bash", "restart.sh", label).redirectErrorStream(true).start();
    String r = new java.io.BufferedReader(new java.io.InputStreamReader(p.getInputStream())).readLine(); p.waitFor(); return String.valueOf(r);
  }
  static Connection open(String url) throws Exception {
    for (int i = 0; ; i++) try { return DriverManager.getConnection(url, "dba", ""); } catch (SQLException e) { if (i == 30) throw e; Thread.sleep(1000); }
  }
  static String one(Throwable e) { String m = String.valueOf(e.getMessage()).replace('\n', ' '); return m.length() > 170 ? m.substring(0, 170) : m; }
  static String rows(ResultSet rs) throws SQLException {
    StringBuilder b = new StringBuilder(); int n = rs.getMetaData().getColumnCount();
    while (rs.next()) { b.append('('); for (int i = 1; i <= n; i++) b.append(i > 1 ? "," : "").append(rs.getString(i)); b.append(')'); }
    rs.close(); return b.toString();
  }
  static void run(Connection c, String s) throws SQLException { if (System.getenv("V") != null) System.out.println("RUN " + s); Statement st = c.createStatement(); st.execute(s); st.close(); }
  static void warnSetup(Connection c, String[] l) { for (String s : l) try { run(c, s); } catch (SQLException e) { System.out.println("SETUP-ERR " + s + " -> " + one(e)); } }
  public static void main(String[] a) throws Exception {
    String url = a[0]; String only = a[1]; boolean ddl = a[2].equals("1"); int n = Integer.parseInt(a[3]);
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
    if (only.equals("list")) { for (String[] c : C) System.out.println(c[0]); return; }
    if (only.equals("setup")) { Connection s = DriverManager.getConnection(url, "dba", ""); try { run(s, "drop trigger tr9482"); } catch (SQLException e) { } warnSetup(s, SETUP); s.close(); return; }
    String label = a[4], was = pid(label);
    for (String[] c : C) {
      if (!only.equals("all") && !("," + only + ",").contains("," + c[0] + ",")) continue;
      StringBuilder o = new StringBuilder(c[0]).append(": ");
      try {
        Connection s = open(url); warnSetup(s, RESET); s.close();
        Connection b = DriverManager.getConnection(url, "dba", ""), d = DriverManager.getConnection(url, "dba", "");
        b.setAutoCommit(true); d.setAutoCommit(true);
        PreparedStatement ps = b.prepareStatement(c[2]);
        for (int i = 1; i <= n; i++) {
          if (i > 1 && c[4].length() > 0) for (String r : c[4].split("\\|")) run(b, r);
          if (i > 1 && ddl) for (String tb : tabs(c)) run(d, "alter table " + tb + (i % 2 == 0 ? " add partition partitions 1" : " coalesce partition 1"));
          if (c[3].length() > 0) ps.setInt(1, Integer.parseInt(c[3]));
          boolean q = ps.execute(); String res = q ? rows(ps.getResultSet()) : "n=" + ps.getUpdateCount();
          if (c[5] != null) { Statement ck = d.createStatement(); res += rows(ck.executeQuery(c[5])); ck.close(); }
          o.append(" [").append(i).append("] ").append(res);
        }
        ps.close(); b.close(); d.close();
      } catch (Throwable e) { o.append(" ERR ").append(one(e)); }
      if (o.indexOf(" ERR ") >= 0) { Thread.sleep(3000); String now = pid(label); if (!now.equals(was)) { o.append(" SERVER-STOPPED"); was = now; } }
      System.out.println(o); System.out.flush();
    }
  }
}
