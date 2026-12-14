// Busy <host> <port> <db> <user> <holders> <url extras> <release after s> [<extra user> [<extra db>]]: <holders> connections each open a transaction
// (autocommit off, an update left uncommitted: nothing a broker could take back), then one more connection is opened
// and timed. The holders roll back after <release after s> seconds (0: never, until the probe ends). Prints
// "EXTRA ok after <ms>" or "EXTRA err=<code> after <ms> <msg>" (#672: does a new connection wait when every session is busy).
import java.sql.*;
import java.util.*;

public class Busy {
  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String base = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::";
    int holders = Integer.parseInt (a[4]); String extra = a[5]; int release = Integer.parseInt (a[6]);
    List<Connection> held = new ArrayList<> ();
    for (int i = 1; i <= holders; i++) {
      Connection c = DriverManager.getConnection (base, a[3], "");
      c.setAutoCommit (false);
      try (Statement s = c.createStatement ()) { s.executeUpdate ("update dba.t set v = v + 1 where id = " + i); }
      held.add (c);
      System.out.println ("HOLD " + i + " in transaction");
    }
    if (release > 0) {
      new Thread (() -> {
        try { Thread.sleep (release * 1000L); for (Connection c : held) c.rollback (); System.out.println ("RELEASED"); }
        catch (Exception e) { System.out.println ("RELEASE err " + e); }
      }).start ();
    }
    long t0 = System.currentTimeMillis ();
    try {
      String xuser = a.length > 7 ? a[7] : a[3];
      String xbase = a.length > 8 ? "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[8] + ":::" : base;
      Connection c = DriverManager.getConnection (xbase + extra, xuser, "");
      try (Statement s = c.createStatement (); ResultSet r = s.executeQuery ("select 1")) { r.next (); }
      System.out.println ("EXTRA ok after " + (System.currentTimeMillis () - t0));
      c.close ();
    } catch (SQLException e) {
      System.out.println ("EXTRA err=" + e.getErrorCode () + " after " + (System.currentTimeMillis () - t0) + " " + e.getMessage ().replace ('\n', ' '));
    }
    for (Connection c : held) { try { c.rollback (); c.close (); } catch (SQLException e) { } }
    System.out.println ("DONE");
  }
}
