// Pool <host> <port> <db> <user> <n> <rounds> <holdSecs>: open n JDBC connections one after another and keep them, run
// "select 1" on every open one round-robin for <rounds> rounds, hold them <holdSecs> s, close.  Prints one line per
// connection (OPEN i ok | OPEN i err=<code>) and the totals (#672: how many of a pool larger than the seats connect).
import java.sql.*;
import java.util.*;

public class Pool {
  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::?connectTimeout=30";
    int n = Integer.parseInt (a[4]), rounds = Integer.parseInt (a[5]), hold = Integer.parseInt (a[6]);
    List<Connection> open = new ArrayList<> ();
    int ok = 0, bad = 0;
    for (int i = 1; i <= n; i++) {
      try {
        Connection c = DriverManager.getConnection (url, a[3], "");
        try (Statement s = c.createStatement (); ResultSet r = s.executeQuery ("select 1")) { r.next (); }
        open.add (c); ok++;
        System.out.println ("OPEN " + i + " ok");
      } catch (SQLException e) {
        bad++;
        System.out.println ("OPEN " + i + " err=" + e.getErrorCode () + " " + e.getMessage ().replace ('\n', ' '));
      }
    }
    int qok = 0, qbad = 0;
    for (int r = 0; r < rounds; r++) {
      for (Connection c : open) {
        try (Statement s = c.createStatement (); ResultSet rs = s.executeQuery ("select 1")) { rs.next (); qok++; }
        catch (SQLException e) { qbad++; System.out.println ("QUERY err=" + e.getErrorCode () + " " + e.getMessage ().replace ('\n', ' ')); }
      }
    }
    System.out.println ("TOTAL open_ok=" + ok + " open_err=" + bad + " query_ok=" + qok + " query_err=" + qbad);
    System.out.println ("HOLDING");
    Thread.sleep (hold * 1000L);
    for (Connection c : open) { try { c.close (); } catch (SQLException e) { } }
    System.out.println ("DONE");
  }
}
