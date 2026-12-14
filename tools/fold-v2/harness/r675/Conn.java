import java.sql.*;

/* Conn <tag> <host> <port> <db> <user> <connectTimeout>: one JDBC connect through the broker and a "select 1";
 * prints "RESULT <tag> OK <ms>" or "RESULT <tag> ERR <code> <ms> <message>" */
public class Conn {
  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = "jdbc:cubrid:" + a[1] + ":" + a[2] + ":" + a[3] + ":::?connectTimeout=" + a[5];
    long t0 = System.nanoTime ();
    try (Connection c = DriverManager.getConnection (url, a[4], "")) {
      try (Statement s = c.createStatement (); ResultSet r = s.executeQuery ("select 1")) { r.next (); }
      System.out.println ("RESULT " + a[0] + " OK " + (System.nanoTime () - t0) / 1000000);
    } catch (SQLException e) {
      System.out.println ("RESULT " + a[0] + " ERR " + e.getErrorCode () + " " + (System.nanoTime () - t0) / 1000000 + " "
                          + String.valueOf (e.getMessage ()).replace ('\n', ' '));
    }
  }
}
