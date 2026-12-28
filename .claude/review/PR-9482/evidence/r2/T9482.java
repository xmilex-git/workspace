import java.sql.*;
public class T9482 {
  static String url; static java.util.concurrent.CyclicBarrier B = new java.util.concurrent.CyclicBarrier(13);
  static void ex(Connection c, String s) throws SQLException { Statement t = c.createStatement(); t.execute(s); t.close(); }
  static Connection con() throws SQLException { Connection c = DriverManager.getConnection(url, "dba", ""); c.setAutoCommit(true); return c; }
  public static void main(String[] a) throws Exception {
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver"); url = a[0]; final Connection c = con(), d = con();
    if (a[1].equals("setup")) { ex(c, "drop table if exists tt, tn"); ex(c, "create table tt (id int primary key, v int) partition by hash (id) partitions 4"); ex(c, "insert into tt select rownum, 0 from db_class limit 40"); ex(c, "create table tn (id int primary key, v int)"); ex(c, "insert into tn values (1, 1)"); return; }
    if (a[1].equals("unlocked")) {
      PreparedStatement u = c.prepareStatement("update tt set v = v + 1 where id = 3"), o = c.prepareStatement("insert into tn (id, v) values (1, 1) on duplicate key update v = (select max(v) from tt where id = 3)");
      u.executeUpdate(); o.executeUpdate(); ex(d, "alter table tt comment = 'zero'"); o.executeUpdate(); o.executeUpdate();
      for (int i = 0; i < 4; i++) { u.executeUpdate(); o.executeUpdate(); if (i % 2 == 1) ex(d, "alter table tt comment = 'c" + i + "'"); }
      return;
    }
    ex(d, "alter table tt comment = 'two'"); Thread[] w = new Thread[13];
    for (int n = 0; n < 13; n++) { final int k = n; final java.util.concurrent.CyclicBarrier g = B; w[n] = new Thread() { public void run() { try { Connection e = con(); g.await();
      if (k == 0) for (int i = 0; i < 5; i++) { Thread.sleep(40); ex(e, "alter table tt comment = 'x" + i + "'"); }
      else if (k <= 3) { PreparedStatement o = e.prepareStatement("insert into tn (id, v) values (" + k + ", 1) on duplicate key update v = (select max(v) from tt where id = 3)"); for (int i = 0; i < 14; i++) o.executeUpdate(); }
      else { PreparedStatement u = e.prepareStatement("update tt set v = v + 1 where id between 1 and 9"); for (int i = 0; i < 10; i++) u.executeUpdate(); }
      e.close(); } catch (Exception x) { System.out.println("ERR " + x.getMessage()); } } }; w[n].start(); }
    for (Thread t : w) t.join();
  }
}
