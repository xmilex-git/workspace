import java.sql.*;

/*
 * args: <broker port> <db> <scenario>
 *   ddl_close  : open result of a main query with a QUERY_CACHE subquery, same-tran ALTER TABLE t2, close result, commit
 *   ddl_commit : same, but commit before closing the (holdable) result
 *   dml_commit : same-tran INSERT INTO t2 (no DDL), commit, close
 */
public class Repro {
    static final String Q = "select c1 from t1 where c1 in (select /*+ QUERY_CACHE */ c2 from t2 where c2 > 0) order by 1";

    static Connection open(String port, String db) throws Exception {
        Connection c = DriverManager.getConnection("jdbc:cubrid:localhost:" + port + ":" + db + ":::", "dba", "");
        c.setAutoCommit(false);
        return c;
    }

    static void step(String s) {
        System.out.println("STEP " + s);
        System.out.flush();
    }

    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String port = a[0], db = a[1], sc = a[2];
        Connection c = open(port, db);
        Statement s = c.createStatement();
        try { s.execute("drop table if exists t1"); s.execute("drop table if exists t2"); } catch (SQLException e) { }
        s.execute("create table t1 (c1 int)");
        s.execute("create table t2 (c2 int)");
        s.execute("insert into t1 select rownum from db_class a, db_class b limit 500");
        s.execute("insert into t2 select rownum from db_class a, db_class b limit 500");
        c.commit();
        step("setup done");

        /* first run: caches the subquery result; the main query reads it back */
        for (int i = 0; i < 2; i++) {
            Statement s1 = c.createStatement();
            ResultSet r = s1.executeQuery(Q);
            int n = 0;
            while (r.next()) n++;
            r.close(); s1.close();
            c.commit();
            step("warm run " + i + " rows=" + n);
        }

        Statement s1 = c.createStatement();
        ResultSet r = s1.executeQuery(Q);
        r.next();
        step("open result first row=" + r.getInt(1));

        Statement s2 = c.createStatement();
        if (sc.startsWith("ddl")) {
            s2.execute("alter table t2 add column x int");
            step("alter table done");
        } else {
            s2.execute("insert into t2 values (1001)");
            step("insert done");
        }
        s2.close();

        try {
            if (sc.equals("ddl_close")) {
                r.close(); s1.close();
                step("result closed");
                c.commit();
                step("committed");
            } else {
                c.commit();
                step("committed");
                int n = 1;
                while (r.next()) n++;
                step("rest read rows=" + n);
                r.close(); s1.close();
                step("result closed");
            }
        } catch (SQLException e) {
            step("ERROR " + e.getErrorCode() + " " + e.getMessage());
        }
        try { c.close(); } catch (SQLException e) { }

        /* is the server alive? */
        Thread.sleep(2000);
        try {
            Connection c2 = open(port, db);
            ResultSet r2 = c2.createStatement().executeQuery("select count(*) from t1");
            r2.next();
            step("alive check count=" + r2.getInt(1));
            c2.close();
        } catch (SQLException e) {
            step("ALIVE-CHECK ERROR " + e.getErrorCode() + " " + e.getMessage());
        }
    }
}
