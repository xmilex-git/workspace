import java.sql.*;

/* B4Jdbc <port> <db> <user> <pass> <step>...
 * One connection, autocommit off. Each step is a SQL statement, or COMMIT, ROLLBACK, SAVEPOINT, SLEEP <sec>,
 * ROWS <query> (every row, columns space-joined), BIG <MiB> (binds a string of that size into b4big),
 * IDS ("ROW <cancel token> - - - - <session id>": what the connect reply gave the driver).
 * -Dalt=<port> adds an altHosts broker, -Dct=<sec> sets connectTimeout.
 * Prints one line per step: "<i> OK <update count or first column of the first row>" or "<i> ERR <code> <message>".
 * A connect failure prints "CONNECT ERR <code> <message>". Exit code 0 either way (the script judges). */
public class B4Jdbc {
    /* the cancel token and the session id the connect reply gave the driver */
    static long[] ids(Connection c) throws Exception {
        Object conn = c;
        java.lang.reflect.Field f = null;
        for (Class<?> k = conn.getClass(); k != null && f == null; k = k.getSuperclass()) try { f = k.getDeclaredField("u_con"); } catch (NoSuchFieldException e) { }
        f.setAccessible(true);
        Object u = f.get(conn);
        java.lang.reflect.Field s = null;
        for (Class<?> k = u.getClass(); k != null && s == null; k = k.getSuperclass()) try { s = k.getDeclaredField("sessionId"); } catch (NoSuchFieldException e) { }
        s.setAccessible(true);
        byte[] sid = (byte[]) s.get(u);
        long token = ((Number) u.getClass().getField("casProcessId").get(u)).longValue() & 0xffffffffL;
        return new long[] { token, java.nio.ByteBuffer.wrap(sid, 8, 4).getInt() & 0xffffffffL };
    }
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String url = "jdbc:cubrid:127.0.0.1:" + a[0] + ":" + a[1] + ":::?connectTimeout=" + System.getProperty("ct", "30")
            + (System.getProperty("alt") != null ? "&altHosts=127.0.0.1:" + System.getProperty("alt") : "");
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
            try {
                if (s.equals("COMMIT")) { c.commit(); System.out.println(tag + "OK commit"); }
                else if (s.equals("ROLLBACK")) { c.rollback(); System.out.println(tag + "OK rollback"); }
                else if (s.equals("IDS")) {
                    long[] v; try { v = ids(c); } catch (Exception e) { throw new SQLException("IDS: " + e); }
                    System.out.println(tag + "ROW " + v[0] + " - - - - " + v[1]); System.out.println(tag + "OK rows");
                }
                else if (s.equals("SAVEPOINT")) { c.setSavepoint("sp" + i); System.out.println(tag + "OK savepoint"); }
                else if (s.startsWith("ROWS ")) try (Statement st = c.createStatement(); ResultSet rs = st.executeQuery(s.substring(5))) {
                    int n = rs.getMetaData().getColumnCount();
                    while (rs.next()) { StringBuilder b = new StringBuilder(tag + "ROW"); for (int k = 1; k <= n; k++) b.append(' ').append(rs.getString(k)); System.out.println(b); }
                    System.out.println(tag + "OK rows");
                }
                else if (s.startsWith("BIG ")) try (PreparedStatement ps = c.prepareStatement("INSERT INTO b4big VALUES (?)")) {
                    char[] big = new char[Integer.parseInt(s.substring(4)) * 1024 * 1024]; java.util.Arrays.fill(big, 'x');
                    ps.setString(1, new String(big)); System.out.println(tag + "OK " + ps.executeUpdate());
                }
                else if (s.startsWith("SLEEP ")) { Thread.sleep(1000L * Integer.parseInt(s.substring(6))); System.out.println(tag + "OK sleep"); }
                else try (Statement st = c.createStatement()) {
                    if (st.execute(s)) {
                        try (ResultSet rs = st.getResultSet()) { System.out.println(tag + "OK " + (rs.next() ? rs.getString(1) : "(no row)")); }
                    } else System.out.println(tag + "OK " + st.getUpdateCount());
                }
            } catch (SQLException e) {
                System.out.println(tag + "ERR " + e.getErrorCode() + " " + e.getMessage().replace('\n', ' '));
            }
        }
        try { c.close(); } catch (SQLException e) { System.out.println("CLOSE ERR " + e.getErrorCode()); }
    }
}
