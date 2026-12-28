import java.sql.*;
// one PreparedStatement in autocommit, three executions; the second one takes the plan from the cache
public class Two {
  static Connection c;
  static void run (String name, String sql, int[][] binds) throws Exception {
    PreparedStatement ps = c.prepareStatement (sql);
    for (int[] b : binds) {
      for (int i = 0; i < b.length; i++) ps.setInt (i + 1, b[i]);
      try { System.out.println (name + " " + java.util.Arrays.toString (b) + " -> " + ps.executeUpdate ()); }
      catch (SQLException e) { System.out.println (name + " " + java.util.Arrays.toString (b) + " -> ERR " + e.getErrorCode ()); }
    }
    ps.close ();
  }
  static void q (String sql) throws Exception {
    Statement s = c.createStatement (); ResultSet r = s.executeQuery (sql); StringBuilder b = new StringBuilder ();
    while (r.next ()) { for (int i = 1; i <= r.getMetaData ().getColumnCount (); i++) b.append (r.getString (i)).append (' '); b.append ("| "); }
    System.out.println ("  = " + b); s.close ();
  }
  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    c = DriverManager.getConnection ("jdbc:cubrid:localhost:" + a[0] + ":" + a[1] + ":dba::", "dba", "");
    c.setAutoCommit (true);
    Statement s = c.createStatement ();
    for (String d : new String[] { "drop table if exists jc", "drop table if exists jq", "drop table if exists jp",
      "create table jp(id int primary key, x int)", "insert into jp values(1,1),(2,2),(3,3)",
      "create table jq(id int, x int) partition by hash(id) partitions 3", "insert into jq values(1,1),(2,2),(3,9)",
      "create table jc(id int primary key, pid int, z int, constraint jf foreign key(pid) references jp(id))",
      "insert into jc values(1,1,0),(2,2,0)" }) s.execute (d);
    int[][] z = { {5, 1}, {6, 1}, {7, 2} };
    run ("update z", "update jc set z=? where id=?", z);
    run ("update pid", "update jc set pid=? where id=?", new int[][] { {2, 1}, {9, 1}, {3, 1}, {8, 2} });
    run ("update id", "update jc set id=? where id=?", new int[][] { {11, 1}, {12, 2}, {1, 11}, {2, 12} });
    run ("insert", "insert into jc values(?,?,0)", new int[][] { {21, 1}, {22, 9}, {23, 3} });
    run ("odku z", "insert into jc values(?,?,0) on duplicate key update z=(select max(x) from jq where id=2)", new int[][] { {1, 1}, {1, 9}, {2, 1} });
    run ("odku pid", "insert into jc values(?,?,0) on duplicate key update pid=(select max(x) from jq where id=3)", new int[][] { {1, 1}, {1, 1}, {2, 1} });
    run ("merge z", "merge into jc using (select ? k from db_root) s on (jc.id=s.k) when matched then update set jc.z=(select max(x) from jq where id=1)", new int[][] { {1}, {1}, {2} });
    run ("merge pid", "merge into jc using (select ? k from db_root) s on (jc.id=s.k) when matched then update set jc.pid=(select max(x) from jq where id=3)", new int[][] { {1}, {1}, {2} });
    run ("replace", "replace into jc values(?,?,0)", new int[][] { {1, 2}, {1, 9}, {2, 3} });
    q ("select id, pid, z from jc order by id");
    c.close ();
  }
}
