import java.io.File;
import java.sql.*;

/* R680Jdbc <go-file> <url>...: one connection per URL, SELECT n FROM whoami on each, then idle until <go-file>
 * exists, then the same SELECT on the same connections. A line per connection and round:
 * "<round> <url-index> <node>" or "<round> <url-index> ERR <code> <message>". */
public class R680Jdbc {
    static String who(Connection c) {
        try (Statement s = c.createStatement(); ResultSet r = s.executeQuery("SELECT n FROM whoami")) {
            return r.next() ? r.getString(1) : "EMPTY";
        } catch (SQLException e) {
            return "ERR " + e.getErrorCode() + " " + String.valueOf(e.getMessage()).split("\n")[0];
        }
    }

    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        File go = new File(a[0]);
        Connection[] c = new Connection[a.length - 1];
        for (int i = 1; i < a.length; i++) {
            c[i - 1] = DriverManager.getConnection(a[i], "dba", "");
            c[i - 1].setAutoCommit(true);
            System.out.println("before " + i + " " + who(c[i - 1]));
        }
        System.out.println("idle");
        System.out.flush();
        for (int t = 0; t < 1200 && !go.exists(); t++) {
            Thread.sleep(100);
        }
        for (int i = 1; i < a.length; i++) {
            System.out.println("after " + i + " " + who(c[i - 1]));
        }
        for (Connection x : c) {
            x.close();
        }
    }
}
