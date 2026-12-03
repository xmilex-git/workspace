import java.sql.*;

/* M650Jdbc <port> <db> <alt port or -> [lazy] - connects with altHosts=127.0.0.1:<alt>, runs SELECT 1.
 * Prints "OK <value>" or "ERR <code> <message>". */
public class M650Jdbc {
    public static void main(String[] a) throws Exception {
        Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
        String url = "jdbc:cubrid:127.0.0.1:" + a[0] + ":" + a[1] + ":::?connectTimeout=10"
            + (a[2].equals("-") ? "" : "&altHosts=127.0.0.1:" + a[2]) + (a.length > 3 ? "&useLazyConnection=true" : "");
        try (Connection c = DriverManager.getConnection(url, "dba", ""); Statement st = c.createStatement();
             ResultSet rs = st.executeQuery("SELECT 1")) {
            rs.next(); System.out.println("OK " + rs.getString(1));
        } catch (SQLException e) {
            System.out.println("ERR " + e.getErrorCode() + " " + e.getMessage().replace('\n', ' '));
        }
    }
}
