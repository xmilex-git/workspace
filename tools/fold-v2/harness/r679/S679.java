import java.sql.*;

/* S679 <broker port> <db> <busy|intran|idle> <seconds>: one driver session that stays in one state. */
public class S679 {
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        int sec = Integer.parseInt(a[3]);
        try (Connection c = DriverManager.getConnection("jdbc:cubrid:localhost:" + a[0] + ":" + a[1] + ":::", "dba", "")) {
            Statement s = c.createStatement();
            if (a[2].equals("busy")) {
                ResultSet r = s.executeQuery("select /* jbusy679 */ sleep(" + sec + ")");
                r.next();
            } else if (a[2].equals("intran")) {
                c.setAutoCommit(false);
                s.executeUpdate("insert /* jtran679 */ into t679 values (2)");
                Thread.sleep(sec * 1000L);
                c.rollback();
            } else {
                ResultSet r = s.executeQuery("select /* jidle679 */ 1");
                r.next();
                r.close();
                Thread.sleep(sec * 1000L);
            }
            System.out.println(a[2] + " ok");
        }
    }
}
