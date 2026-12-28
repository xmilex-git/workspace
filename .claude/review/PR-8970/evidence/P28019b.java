import java.sql.*;

public class P28019b {
  static String rep (char ch, int n) { StringBuilder b = new StringBuilder (); for (int i = 0; i < n; i++) b.append (ch); return b.toString (); }

  static void q (Connection c, String label, String sql) {
    try (Statement p = c.createStatement (); ResultSet r = p.executeQuery (sql)) {
      StringBuilder out = new StringBuilder ();
      int n = 0;
      while (r.next ()) { n++; out.append (r.getString (1)).append (','); }
      System.out.println (label + " rows=" + n + " [" + out + "]");
    } catch (SQLException e) {
      System.out.println (label + " error " + e.getErrorCode () + " " + e.getMessage ().split ("\n")[0]);
    }
  }

  static String op (String arm2, String subqCast) {
    return "select t.c1 from t where ((case t.c0 when 'x' then t.c0 when t.c0 then " + arm2
      + " when t.c0 then t.c0 else null end) >= some (select t.c0 from t where t.c1 = cast(" + subqCast
      + " as bigint))) and (t.c0 != t.c0 and not (t.c0 <> ''))";
  }

  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = a[0];
    String Y = "'" + rep ('y', 300) + "'";
    String[][] cases = {
      {"C1tc  (TC PR Case 1, cast(t.c1))", op ("t.c0", "t.c1") + " union all " + op ("t.c0", "t.c1")},
      {"C2tc  (TC PR Case 2, one operand)", op ("t.c0", "t.c1")},
      {"V1    (arm 2 = 300-byte literal, union all)", op (Y, "t.c1") + " union all " + op (Y, "t.c1")},
      {"V2    (arm 2 = 300-byte literal, one operand)", op (Y, "t.c1")},
    };
    for (String[] cs : cases) {
      Connection c = DriverManager.getConnection (url, "dba", "");
      c.setAutoCommit (true);
      if (cs == cases[0]) {
        try (Statement s = c.createStatement ()) {
          s.execute ("drop table if exists t");
          s.execute ("create table t (c0 varchar, c1 double)");
          s.execute ("insert into t values ('', 1), ('a', 2), ('3', 3)");
        }
      }
      q (c, cs[0], cs[1]);
      q (c, cs[0] + " again", cs[1]);
      try { c.close (); } catch (SQLException e) { System.out.println ("close " + e.getErrorCode ()); }
    }
  }
}
