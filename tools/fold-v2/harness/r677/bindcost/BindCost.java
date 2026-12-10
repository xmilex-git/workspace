import java.sql.*;

/* BindCost <url> <n>: n executes of a 1-bind select, then n executes of a 10-bind update; prints wall ms of each */
public class BindCost {
  public static void main(String[] a) throws Exception {
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
    int n = Integer.parseInt(a[1]);
    try (Connection c = DriverManager.getConnection(a[0], "dba", "")) {
      c.setAutoCommit(false);
      try (PreparedStatement s = c.prepareStatement("select s1 from bc where a = ?")) {
        for (int w = 0; w < 2; w++) {
          long t0 = System.nanoTime();
          for (int i = 0; i < n; i++) {
            s.setInt(1, i % 1000);
            try (ResultSet r = s.executeQuery()) { r.next(); }
          }
          if (w == 1) System.out.println("select1 ms " + (System.nanoTime() - t0) / 1000000);
        }
      }
      try (PreparedStatement s = c.prepareStatement(
          "update bc set s1=?, s2=?, s3=?, s4=?, s5=?, i1=?, i2=?, i3=?, i4=? where a = ?")) {
        for (int w = 0; w < 2; w++) {
          long t0 = System.nanoTime();
          for (int i = 0; i < n; i++) {
            for (int k = 1; k <= 5; k++) s.setString(k, "value-of-twenty-ch" + (i % 90 + 10));
            for (int k = 6; k <= 9; k++) s.setInt(k, i + k);
            s.setInt(10, i % 1000);
            s.executeUpdate();
            if (i % 1000 == 999) c.commit();
          }
          c.commit();
          if (w == 1) System.out.println("update10 ms " + (System.nanoTime() - t0) / 1000000);
        }
      }
    }
  }
}
