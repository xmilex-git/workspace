import java.sql.*;
public class P9482 {
  // url setup | url run <sql> <n> <bindmax>
  public static void main(String[] a) throws Exception {
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
    Connection c = DriverManager.getConnection(a[0], "dba", ""); c.setAutoCommit(true); Statement s = c.createStatement();
    if (a[1].equals("setup")) {
      String[] q = {"drop table if exists h16, h512, o", "create table h16 (id int primary key, v int) partition by hash (id) partitions 16", "create table h512 (id int primary key, v int) partition by hash (id) partitions 512",
        "create table o (id int)", "insert into o select rownum from db_class a, db_class b, db_class c limit 3000", "insert into h16 select id, 0 from o", "insert into h512 select id, 0 from o", "update statistics on h16, h512, o"};
      for (String x : q) try { s.execute(x); } catch (SQLException e) { System.out.println("ERR " + x + " " + e.getMessage()); }
      return;
    }
    PreparedStatement p = c.prepareStatement(a[2]); int n = Integer.parseInt(a[3]); boolean b = a[2].contains("?"); long t = System.nanoTime(); String r = "";
    for (int i = 0; i < n; i++) { if (b) p.setInt(1, i % 3000 + 1); if (p.execute()) { ResultSet rs = p.getResultSet(); while (rs.next()) r = rs.getString(1); rs.close(); } }
    System.out.println("last=" + r + " ms=" + (System.nanoTime() - t) / 1000000);
  }
}
