import java.sql.*;
import cubrid.jdbc.driver.CUBRIDStatement;

/* P663Jdbc <port> <db> fixture | plan | trace : creates the two tables, or prints the plan of each probe query. */
public class P663Jdbc {
    static final String[] Q = {
        "select /*+ recompile */ count(*) from p663s a, p663s b where a.b = b.b",
        "select /*+ recompile */ count(b) from p663s where b > 0",
        "select /*+ recompile */ count(*) from p663s a, p663s b, p663s c where a.b = b.b and b.a = c.a and c.b > 10",
        "select /*+ recompile */ count(*) from p663l a, p663l b where a.b = b.b",
        "select /*+ recompile */ count(b) from p663l where b > 0",
    };
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        try (Connection c = DriverManager.getConnection("jdbc:cubrid:127.0.0.1:" + a[0] + ":" + a[1] + ":::?connectTimeout=60", "dba", "");
             Statement st = c.createStatement()) {
            if (a[2].equals("fixture")) {
                st.execute("drop table if exists p663s, p663l");
                st.execute("create table p663s (a int primary key, b int)");
                st.execute("create table p663l (a int primary key, b int)");
                st.execute("insert into p663s select rownum, rownum from db_class x, db_class y, db_class z limit 50000");
                st.execute("insert into p663l select rownum, rownum from db_class x, db_class y, db_class z limit 300000");
                st.execute("update statistics on p663s, p663l with fullscan");
                c.commit();
                System.out.println("FIXTURE ok");
                return;
            }
            if (a[2].equals("trace")) {
                /* what the executor does with the small table: the server's own threshold decides */
                st.execute("set trace on");
                try (ResultSet rs = st.executeQuery(Q[1])) { rs.next(); }
                try (ResultSet rs = st.executeQuery("show trace")) { rs.next(); System.out.println(rs.getString(1)); }
                return;
            }
            for (int i = 0; i < Q.length; i++) {
                System.out.println("Q" + (i + 1) + ": " + Q[i]);
                System.out.println(((CUBRIDStatement) st).getQueryplan(Q[i]));
            }
        }
    }
}
