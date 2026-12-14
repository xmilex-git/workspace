import java.sql.*;

/* S673 tokens <port> <db> <n> <hold s>: n sessions, prints each session's token (the CAS pid of its connect reply), holds them.
 * S673 sleep <port> <db> <s>: one session prints its token, runs SELECT SLEEP(s), prints what became of it. */
public class S673 {
    static String tok(Connection c) throws Exception {
        java.lang.reflect.Field f = null;
        for (Class<?> k = c.getClass(); k != null && f == null; k = k.getSuperclass()) try { f = k.getDeclaredField("u_con"); } catch (NoSuchFieldException e) { }
        f.setAccessible(true);
        Object u = f.get(c);
        return String.valueOf(u.getClass().getField("casProcessId").get(u));
    }
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String url = "jdbc:cubrid:127.0.0.1:" + a[1] + ":" + a[2] + ":::";
        if (a[0].equals("tokens")) {
            int n = Integer.parseInt(a[3]);
            Connection[] cs = new Connection[n];
            for (int i = 0; i < n; i++) { cs[i] = DriverManager.getConnection(url, "dba", ""); System.out.println("TOKEN " + tok(cs[i])); }
            System.out.println("HELD"); System.out.flush();
            Thread.sleep(Integer.parseInt(a[4]) * 1000L);
            for (Connection c : cs) c.close();
        } else {
            Connection c = DriverManager.getConnection(url, "dba", "");
            System.out.println("TOKEN " + tok(c)); System.out.flush();
            long t0 = System.currentTimeMillis();
            try { c.createStatement().executeQuery("SELECT SLEEP(" + a[3] + ")"); System.out.println("STMT completed " + (System.currentTimeMillis() - t0)); }
            catch (SQLException e) { System.out.println("STMT cancelled " + (System.currentTimeMillis() - t0) + " " + e.getErrorCode()); }
            c.close();
        }
    }
}
