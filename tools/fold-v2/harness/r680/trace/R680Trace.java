import java.io.File;
import java.io.FileOutputStream;
import java.sql.*;

/* R680Trace <trace file> <dir> <url> [tran]: the clients of a HaNotice trace run. Two connections (c1, c2) read once, then
 * idle; after <dir>/go1 c1 reads again, after <dir>/go2 c2 does. Before each read after the start it appends a
 * marker to the trace file ("Mark what=reconnect c=<k>"), so events.py knows whose connection the broker parks next.
 * With "tran", c1 holds a transaction open (auto-commit off, one read) across the wait and commits after go1, then
 * reads again.
 * System.nanoTime is CLOCK_MONOTONIC on Linux, the clock of the engine's events. */
public class R680Trace {
    static String trace;

    static void mark(String what) throws Exception {
        try (FileOutputStream out = new FileOutputStream(trace, true)) {
            out.write(("TLATRACE " + System.nanoTime() + " 0 Mark " + what + "\n").getBytes());
        }
    }

    static String read(Connection c) {
        try (Statement s = c.createStatement(); ResultSet r = s.executeQuery("SELECT 1 FROM db_root")) {
            return r.next() ? "OK" : "EMPTY";
        } catch (SQLException e) {
            return "ERR " + e.getErrorCode();
        }
    }

    static void await(File f) throws Exception {
        for (int t = 0; t < 1200 && !f.exists(); t++) {
            Thread.sleep(100);
        }
    }

    public static void main(String[] a) throws Exception {
        trace = a[0];
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        final boolean tran = a.length > 3 && a[3].equals("tran");
        Connection[] c = new Connection[2];
        for (int k = 0; k < 2; k++) {
            c[k] = DriverManager.getConnection(a[2], "dba", "");
            c[k].setAutoCommit(!(tran && k == 0));
            System.out.println("c" + (k + 1) + " " + read(c[k]));
        }
        System.out.println("idle");
        System.out.flush();
        for (int k = 0; k < 2; k++) {
            await(new File(a[1], "go" + (k + 1)));
            if (tran && k == 0) {
                try {
                    c[k].commit();
                    System.out.println("c1 commit OK");
                } catch (SQLException e) {
                    System.out.println("c1 commit ERR " + e.getErrorCode());
                }
            }
            mark("what=reconnect c=" + (k + 1));
            System.out.println("c" + (k + 1) + " after " + read(c[k]));
            System.out.flush();
        }
        mark("what=end");
        for (Connection x : c) {
            try { x.close(); } catch (SQLException e) { }
        }
    }
}
