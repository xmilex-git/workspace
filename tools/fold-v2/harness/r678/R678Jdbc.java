import java.io.File;
import java.sql.*;

/* r678 smoke driver: java R678Jdbc HOST PORT DB USER command...
 *   q:SQL       query, prints the first column of every row
 *   rows:SQL    query, prints every row as a|b|c
 *   u:SQL       update
 *   pq:SQL|T:V|...  prepared query with binds: T is i (int), l (long), d (double), s (string), t (timestamp), n (null)
 *   s:N         sleep N seconds
 *   w:FILE      wait until FILE exists
 *   touch:FILE  create FILE
 *   batch:SQL;;SQL...  Statement.executeBatch (the request execute_batch), prints the counts
 * A failed command prints "ERR <code> <message>" and the run goes on. */
public class R678Jdbc {
    static void say(String s) { System.out.println("R: " + s); System.out.flush(); }

    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String url = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::?connectTimeout=90";
        Connection c;
        try {
            c = DriverManager.getConnection(url, a[3], "");
        } catch (SQLException e) {
            say("CONNECT ERR " + e.getErrorCode() + " " + e.getMessage().trim().replace('\n', ' '));
            System.exit(3);
            return;
        }
        say("connected");
        for (int i = 4; i < a.length; i++) {
            String cmd = a[i];
            int colon = cmd.indexOf(':');
            String op = cmd.substring(0, colon), arg = cmd.substring(colon + 1);
            try {
                if (op.equals("s")) {
                    Thread.sleep((long) (Double.parseDouble(arg) * 1000));
                } else if (op.equals("w")) {
                    while (!new File(arg).exists()) Thread.sleep(100);
                } else if (op.equals("touch")) {
                    new File(arg).createNewFile();
                } else if (op.equals("batch")) {
                    try (Statement st = c.createStatement()) {
                        for (String q : arg.split(";;")) st.addBatch(q);
                        StringBuilder sb = new StringBuilder();
                        for (int n : st.executeBatch()) sb.append(n).append(' ');
                        say("batch " + sb.toString().trim());
                    } catch (BatchUpdateException e) {
                        say("ERR " + e.getErrorCode() + " " + e.getMessage().trim().replace('\n', ' '));
                    }
                } else if (op.equals("u")) {
                    try (Statement st = c.createStatement()) { say("u " + st.executeUpdate(arg)); }
                } else if (op.equals("q") || op.equals("rows")) {
                    try (Statement st = c.createStatement(); ResultSet rs = st.executeQuery(arg)) {
                        int n = rs.getMetaData().getColumnCount();
                        while (rs.next()) {
                            StringBuilder sb = new StringBuilder();
                            for (int k = 1; k <= (op.equals("q") ? 1 : n); k++) { if (k > 1) sb.append('|'); sb.append(rs.getString(k)); }
                            say(op + " " + sb);
                        }
                    }
                } else if (op.equals("pq")) {
                    String[] p = arg.split("\\|");
                    try (PreparedStatement ps = c.prepareStatement(p[0])) {
                        for (int k = 1; k < p.length; k++) {
                            String t = p[k].substring(0, 1), v = p[k].substring(2);
                            if (t.equals("i")) ps.setInt(k, Integer.parseInt(v));
                            else if (t.equals("l")) ps.setLong(k, Long.parseLong(v));
                            else if (t.equals("d")) ps.setDouble(k, Double.parseDouble(v));
                            else if (t.equals("s")) ps.setString(k, v);
                            else if (t.equals("t")) ps.setTimestamp(k, Timestamp.valueOf(v));
                            else ps.setNull(k, Types.VARCHAR);
                        }
                        try (ResultSet rs = ps.executeQuery()) { while (rs.next()) say("pq " + rs.getString(1)); }
                    }
                }
            } catch (SQLException e) {
                say("ERR " + e.getErrorCode() + " " + e.getMessage().trim().replace('\n', ' '));
            }
        }
        try { c.close(); } catch (SQLException e) { }
        say("done");
    }
}
