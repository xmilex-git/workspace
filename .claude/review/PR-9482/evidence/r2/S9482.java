import java.sql.*;
import java.util.concurrent.atomic.*;
public class S9482 {
  static String url; static volatile boolean stop; static AtomicLong ok = new AtomicLong(), bad = new AtomicLong(), err = new AtomicLong(), ddl = new AtomicLong();
  static java.util.Map<String, Integer> msg = new java.util.concurrent.ConcurrentHashMap<String, Integer>();
  static Connection con() throws SQLException { Connection c = DriverManager.getConnection(url, "dba", ""); c.setAutoCommit(true); return c; }
  static void ex(Connection c, String s) throws SQLException { Statement t = c.createStatement(); t.execute(s); t.close(); }
  static void note(SQLException e) { err.incrementAndGet(); String m = String.valueOf(e.getMessage()).replaceAll("[0-9]+", "N"); msg.merge(m.length() > 90 ? m.substring(0, 90) : m, 1, Integer::sum); }
  public static void main(String[] a) throws Exception {
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver"); url = a[0]; int secs = Integer.parseInt(a[1]); Connection c = con();
    for (String s : new String[] {"drop table if exists sp, st", "create table sp (k int, x int) partition by hash (k) partitions 4", "insert into sp select rownum, rownum * 10 from db_class limit 40", "create table st (id int primary key, v int)"}) ex(c, s);
    for (int i = 1; i <= 8; i++) ex(c, "insert into st values (" + i + ", 0)");
    Thread[] w = new Thread[13];
    for (int n = 0; n < 13; n++) { final int k = n; w[n] = new Thread() { public void run() { while (!stop) try { Connection e = con();
      if (k == 0) { for (int i = 0; !stop; i++) { ex(e, i % 3 == 0 ? "alter table sp add partition partitions 1" : i % 3 == 1 ? "alter table sp coalesce partition 1" : "alter table sp comment = 'c" + i + "'"); ddl.incrementAndGet(); } }
      else if (k <= 8) { PreparedStatement o = e.prepareStatement("insert into st (id, v) values (?, 1) on duplicate key update v = (select max(x) from sp where k = 3)"), q = e.prepareStatement("select v from st where id = ?");
        while (!stop) { o.setInt(1, k); o.executeUpdate(); q.setInt(1, k); ResultSet r = q.executeQuery(); r.next(); if (r.getInt(1) == 30) ok.incrementAndGet(); else bad.incrementAndGet(); r.close(); } }
      else { PreparedStatement q = e.prepareStatement("select x from sp where k = ?"); while (!stop) { q.setInt(1, k); ResultSet r = q.executeQuery(); if (r.next() && r.getInt(1) == k * 10) ok.incrementAndGet(); else bad.incrementAndGet(); r.close(); } }
      e.close(); } catch (SQLException x) { note(x); try { Thread.sleep(200); } catch (InterruptedException y) { } } } }; w[n].start(); }
    Thread.sleep(secs * 1000L); stop = true; for (Thread t : w) t.join(15000);
    System.out.println("ok=" + ok + " wrong=" + bad + " errors=" + err + " ddl=" + ddl + " " + msg); System.exit(0);
  }
}
