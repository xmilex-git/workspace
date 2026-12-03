import java.sql.*;

/* LobJdbc <port> <db> <user> <pass> <step>...
 * One connection, autocommit off. A step is a SQL statement, COMMIT, ROLLBACK, or
 *   LOBW <id> <bytes>  the driver's LOB calls of a write: createBlob (NEW), setBytes (WRITE), INSERT with the locator
 *   LOBR <id>          the driver's LOB calls of a read: SELECT the locator, getBytes (READ)
 * Prints one line per step: "<i> OK <value>" or "<i> ERR@<call> <code> <message>". Exit code 0 either way. */
public class LobJdbc {
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String url = "jdbc:cubrid:127.0.0.1:" + a[0] + ":" + a[1] + ":::?connectTimeout=30";
        Connection c;
        try {
            c = DriverManager.getConnection(url, a[2], a[3]);
        } catch (SQLException e) {
            System.out.println("CONNECT ERR " + e.getErrorCode() + " " + e.getMessage().replace('\n', ' '));
            return;
        }
        c.setAutoCommit(false);
        for (int i = 4; i < a.length; i++) {
            String s = a[i];
            String tag = (i - 3) + " ";
            String at = "sql";
            try {
                if (s.equals("COMMIT")) { at = "commit"; c.commit(); System.out.println(tag + "OK commit"); }
                else if (s.equals("ROLLBACK")) { at = "rollback"; c.rollback(); System.out.println(tag + "OK rollback"); }
                else if (s.startsWith("LOBW ")) {
                    String[] p = s.split(" ");
                    byte[] buf = new byte[Integer.parseInt(p[2])];
                    for (int k = 0; k < buf.length; k++) buf[k] = (byte) (k * 7 + 1);
                    at = "new"; Blob b = c.createBlob();
                    at = "write"; b.setBytes(1, buf);
                    at = "insert";
                    try (PreparedStatement ps = c.prepareStatement("INSERT INTO lobt VALUES (?, ?)")) {
                        ps.setInt(1, Integer.parseInt(p[1])); ps.setBlob(2, b);
                        System.out.println(tag + "OK " + ps.executeUpdate());
                    }
                } else if (s.startsWith("LOBR ")) {
                    at = "select";
                    try (PreparedStatement ps = c.prepareStatement("SELECT b FROM lobt WHERE id = ?")) {
                        ps.setInt(1, Integer.parseInt(s.substring(5)));
                        try (ResultSet rs = ps.executeQuery()) {
                            if (!rs.next()) { System.out.println(tag + "OK (no row)"); continue; }
                            Blob b = rs.getBlob(1);
                            at = "length"; long n = b.length();
                            at = "read"; byte[] r = b.getBytes(1, (int) n);
                            long sum = 0; for (byte x : r) sum += (x & 0xff);
                            System.out.println(tag + "OK len " + n + " read " + r.length + " sum " + sum);
                        }
                    }
                } else try (Statement st = c.createStatement()) {
                    if (st.execute(s)) {
                        try (ResultSet rs = st.getResultSet()) { System.out.println(tag + "OK " + (rs.next() ? rs.getString(1) : "(no row)")); }
                    } else System.out.println(tag + "OK " + st.getUpdateCount());
                }
            } catch (SQLException e) {
                System.out.println(tag + "ERR@" + at + " " + e.getErrorCode() + " " + e.getMessage().replace('\n', ' '));
            }
        }
        try { c.close(); } catch (SQLException e) { System.out.println("CLOSE ERR " + e.getErrorCode()); }
    }
}
