// P731 <host> <port> <db> <user> <sqlfile>: runs the one statement in <sqlfile>, then, on a new connection, a small
// statement that shows whether the server still serves (#731). Prints lines "STEP <name> <result>".
import java.nio.file.*;
import java.sql.*;

public class P731 {
  static void step (String name, String result) { System.out.println ("STEP " + name + " " + result); System.out.flush (); }

  static String err (SQLException e) { return "ERR " + e.getErrorCode () + " " + e.getMessage ().replace ('\n', ' '); }

  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::?connectTimeout=30";
    String sql = new String (Files.readAllBytes (Paths.get (a[4])));
    try (Connection c = DriverManager.getConnection (url, a[3], "")) {
      Statement s = c.createStatement ();
      long t0 = System.nanoTime ();
      boolean rs = s.execute (sql);
      String r = rs ? (s.getResultSet ().next () ? "row " + s.getResultSet ().getString (1) : "no row") : "count " + s.getUpdateCount ();
      c.commit ();
      step ("stmt", "OK " + r + " " + (System.nanoTime () - t0) / 1000000 + "ms");
    } catch (SQLException e) { step ("stmt", err (e)); }
    try (Connection c = DriverManager.getConnection (url, a[3], "")) {
      ResultSet r = c.createStatement ().executeQuery ("select count(*) from t731");
      r.next (); step ("after", "OK " + r.getInt (1));
    } catch (SQLException e) { step ("after", err (e)); }
  }
}
