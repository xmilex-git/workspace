import java.sql.*;
import java.util.*;

// Hold <host> <port> <db> <user> <n>: n connections each open a transaction (an update left uncommitted, so no broker
// can take the session back) and are held until the process is killed. Prints "HELD <n>" once all are open.
public class Hold {
  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::";
    int n = Integer.parseInt (a[4]);
    List<Connection> held = new ArrayList<> ();
    for (int i = 1; i <= n; i++) {
      Connection c = DriverManager.getConnection (url, a[3], "");
      c.setAutoCommit (false);
      try (Statement s = c.createStatement ()) { s.executeUpdate ("update hold_t set v = v + 1 where id = " + i); }
      held.add (c);
    }
    System.out.println ("HELD " + held.size ());
    System.out.flush ();
    Thread.sleep (Long.MAX_VALUE);
  }
}
