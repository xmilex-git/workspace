import java.sql.*;

/* R687Jdbc <port> <db> <cancel-after-ms | 0> <setup-sql | -> <sql>
 * One connection, autocommit off. Runs <setup-sql> (if not "-"), prints "READY <ms since epoch>", then runs <sql>;
 * with cancel-after-ms > 0 another thread calls Statement.cancel () that long after the statement started.
 * <sql> "IDLE <sec>" keeps the session idle that long, then runs SELECT 1.
 * Prints "CANCEL <ms>" when cancel () returned and "END <ms> <elapsed ms> OK|ERR <code> <message>" at the end. */
public class R687Jdbc {
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        Connection c = DriverManager.getConnection("jdbc:cubrid:127.0.0.1:" + a[0] + ":" + a[1] + ":::", "dba", "");
        c.setAutoCommit(false);
        if (!a[3].equals("-")) try (Statement s0 = c.createStatement()) { s0.execute(a[3]); }
        final Statement st = c.createStatement();
        final long after = Long.parseLong(a[2]);
        long t0 = System.currentTimeMillis();
        System.out.println("READY " + t0);
        if (after > 0) {
            Thread t = new Thread(() -> {
                try { Thread.sleep(after); st.cancel(); System.out.println("CANCEL " + System.currentTimeMillis()); }
                catch (Exception e) { System.out.println("CANCEL ERR " + e.getMessage()); }
            });
            t.setDaemon(true); t.start();
        }
        String res;
        try {
            if (a[4].startsWith("IDLE ")) {
                /* the session stays idle inside its transaction, then runs one statement */
                Thread.sleep(1000L * Integer.parseInt(a[4].substring(5)));
                st.execute("select 1 from db_root");
            } else if (st.execute(a[4])) { ResultSet rs = st.getResultSet(); while (rs.next()) { } }
            res = "OK";
        } catch (SQLException e) {
            res = "ERR " + e.getErrorCode() + " " + e.getMessage().replace('\n', ' ');
        }
        long t1 = System.currentTimeMillis();
        System.out.println("END " + t1 + " " + (t1 - t0) + " " + res);
        try { c.rollback(); c.close(); } catch (SQLException e) { System.out.println("CLOSE ERR " + e.getErrorCode()); }
    }
}
