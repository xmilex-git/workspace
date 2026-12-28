import java.sql.*;

public class P8970 {
  static String rep (char ch, int n) { StringBuilder b = new StringBuilder (); for (int i = 0; i < n; i++) b.append (ch); return b.toString (); }

  static void q (Connection c, String label, String sql, String... binds) {
    try (PreparedStatement p = c.prepareStatement (sql)) {
      for (int i = 0; i < binds.length; i++) p.setString (i + 1, binds[i]);
      try (ResultSet r = p.executeQuery ()) {
        StringBuilder out = new StringBuilder ();
        int n = 0;
        while (r.next ()) { n++; out.append (r.getString (1)).append (','); }
        System.out.println (label + " rows=" + n + " [" + out + "]");
      }
    } catch (SQLException e) {
      System.out.println (label + " error " + e.getErrorCode ());
    }
  }

  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    Connection c = DriverManager.getConnection (a[0], "dba", "");
    c.setAutoCommit (true);
    String X = rep ('x', 260);
    try (Statement s = c.createStatement ()) {
      s.execute ("drop table if exists t");
      s.execute ("create table t (c0 varchar, c1 double)");
      s.execute ("insert into t values ('', 1), ('a', 2), ('3', 3)");
    }
    String three = "select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then t.c0 when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))";
    String one = "select t.c1 from t where ((case t.c0 when 'x' then t.c0 end) >= some (select t.c0 from t where t.c1 = cast(t.c0 as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))";
    q (c, "J1 three", three + " union all " + three);
    q (c, "J1 one", one + " union all " + one);
    String sel = "select substr(concat(?, '" + X + "'), 1, 3) from db_root";
    for (String v : new String[] {"A", "B", "A"}) q (c, "J2 select-list long ? " + v, sel, v);
    String selShort = "select substr(concat(?, 'xx'), 1, 3) from db_root";
    for (String v : new String[] {"A", "B"}) q (c, "J2 select-list short ? " + v, selShort, v);
    String wh = "select count(*) from t where c0 = substr(concat(?, '" + X + "'), 1, 1)";
    for (String v : new String[] {"a", "3", "a"}) q (c, "J3 where long ? " + v, wh, v);
    for (String v : new String[] {"A", "B"}) q (c, "J4 literal long " + v, "select substr(concat('" + v + "', '" + X + "'), 1, 3) from db_root");
    c.close ();
  }
}
