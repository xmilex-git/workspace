import java.io.*;
import java.sql.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

/* workspace #684: weak class locks on the fastpath against DDL (strong class locks), lockdb, timeouts, a deadlock,
 * an escalation, the foreign key parent check and a DML/DDL mix. OBS lines must equal the baseline install's. */
public class Fp684Trace {
  static String url;
  static String db;
  static Connection open(boolean auto) throws Exception {
    Connection c = DriverManager.getConnection(url, "dba", "");
    c.setAutoCommit(auto);
    return c;
  }
  static void ex(Connection c, String sql) throws SQLException {
    try (Statement s = c.createStatement()) { s.execute(sql); }
  }
  static long q1(Connection c, String sql) throws SQLException {
    try (Statement s = c.createStatement(); ResultSet r = s.executeQuery(sql)) { r.next(); return r.getLong(1); }
  }
  static String lockdb() throws Exception {
    Process p = new ProcessBuilder("cubrid", "lockdb", db).redirectErrorStream(true).start();
    p.getOutputStream().close();
    StringBuilder sb = new StringBuilder();
    try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
      String l; while ((l = r.readLine()) != null) sb.append(l).append('\n');
    }
    p.waitFor();
    return sb.toString();
  }
  /* the lock modes lockdb prints in the block of a class */
  static String classLocks(String dump, String cls) {
    StringBuilder sb = new StringBuilder();
    for (String blk : dump.split("\nOID =")) {
      if (!blk.contains("= " + cls) && !blk.contains("." + cls)) continue;
      for (String l : blk.split("\n")) {
        l = l.trim();
        if (l.startsWith("Tran_index") || l.startsWith("Total mode") || l.contains("LOCK HOLDERS") || l.contains("LOCK WAITERS"))
          sb.append(l.replaceAll("Tran_index = +[0-9]+", "Tran_index = N").replaceAll("Start_waiting_at = .*", "").replaceAll("Wait_for_secs = .*", "")).append(" | ");
      }
    }
    return sb.toString();
  }
  static Future<String> async(ExecutorService es, Connection c, String sql) {
    return es.submit(() -> { try { ex(c, sql); return "ok"; } catch (SQLException e) { return "err " + e.getErrorCode(); } });
  }
  public static void main(String[] a) throws Exception {
    url = "jdbc:cubrid:localhost:" + a[0] + ":" + a[1] + ":::";
    db = a[1];
    Class.forName("cubrid.jdbc.driver.CUBRIDDriver");
    ExecutorService es = Executors.newCachedThreadPool();
    Connection s = open(true);
    final String tracePath = a[2];
    for (String t : new String[] {"fp_t1", "fp_t2", "fp_t3", "fp_t4"}) {
      ex(s, "create table " + t + " (id int primary key, v int)");
      ex(s, "insert into " + t + " select rownum, rownum from db_class a, db_class b limit 200");
    }
    ex(s, "create table fp_p (id int primary key)");
    ex(s, "create table fp_c (id int primary key, pid int, foreign key (pid) references fp_p (id))");
    ex(s, "insert into fp_p values (1), (2), (3)");
    ex(s, "insert into fp_c values (1, 1)");

    s.close();
    Thread.sleep(1000);
    new FileOutputStream(tracePath).close();	/* the server appends: the run starts with nothing locked */
    System.out.println("TRACE START");
    /* 1: lockdb shows the weak class lock of an open reader and of an open writer */
    Connection A = open(false), B = open(false);
    System.out.println("OBS 1 count " + q1(A, "select count(*) from fp_t1"));
    ex(B, "update fp_t1 set v = v + 1 where id = 1");
    System.out.println("OBS 1 lockdb " + classLocks(lockdb(), "fp_t1"));
    /* a second dump finds them in the lock table */
    System.out.println("OBS 1 lockdb again " + classLocks(lockdb(), "fp_t1"));
    B.rollback();

    /* 2: DDL waits for the reader, lockdb shows the waiter, the commit lets it through */
    Future<String> f = async(es, B, "alter table fp_t1 add column c2 int");
    Thread.sleep(1500);
    System.out.println("OBS 2 ddl done before commit " + f.isDone());
    System.out.println("OBS 2 lockdb " + classLocks(lockdb(), "fp_t1"));
    /* a new reader queues behind the waiting DDL */
    Connection C = open(true);
    Future<String> fr = es.submit(() -> { try { return "count " + q1(C, "select count(c2) from fp_t1"); } catch (SQLException e) { return "err " + e.getErrorCode(); } });
    Thread.sleep(1000);
    System.out.println("OBS 2 reader done before commit " + fr.isDone());
    A.commit();
    System.out.println("OBS 2 ddl " + f.get(60, TimeUnit.SECONDS));
    B.commit();
    System.out.println("OBS 2 reader " + fr.get(60, TimeUnit.SECONDS));

    /* 3: lock timeout of a DDL behind a reader, then the reader goes on and the fastpath is open again */
    System.out.println("OBS 3 count " + q1(A, "select count(*) from fp_t2"));
    ex(B, "set transaction lock timeout 1");
    try { ex(B, "alter table fp_t2 add column c2 int"); System.out.println("OBS 3 ddl ok"); }
    catch (SQLException e) { System.out.println("OBS 3 ddl err " + e.getErrorCode()); }
    B.rollback();
    ex(B, "set transaction lock timeout infinite");
    System.out.println("OBS 3 count again " + q1(A, "select count(*) from fp_t2"));
    ex(A, "update fp_t2 set v = 0 where id = 2");
    System.out.println("OBS 3 lockdb " + classLocks(lockdb(), "fp_t2"));
    A.commit();
    System.out.println("OBS 3 other reader " + q1(C, "select v from fp_t2 where id = 2"));

    /* 4: a deadlock through two classes: weak holders, then each asks for a strong lock on the other's class */
    ex(A, "insert into fp_t1 (id, v) values (1001, 1)");
    ex(B, "insert into fp_t2 (id, v) values (1001, 1)");
    Future<String> fa = async(es, A, "alter table fp_t2 add column c3 int");
    Thread.sleep(500);
    Future<String> fb = async(es, B, "alter table fp_t1 add column c3 int");
    String ra = fa.get(120, TimeUnit.SECONDS), rb = fb.get(120, TimeUnit.SECONDS);
    int errs = (ra.startsWith("err") ? 1 : 0) + (rb.startsWith("err") ? 1 : 0);
    System.out.println("OBS 4 deadlock errors " + errs);
    A.rollback(); B.rollback();
    System.out.println("OBS 4 counts " + q1(C, "select count(*) from fp_t1") + " " + q1(C, "select count(*) from fp_t2"));

    /* 5: an escalation raises the class lock for the statement; another transaction reads and writes after it */
    ex(A, "update fp_t3 set v = v + 1 where id <= 150");
    System.out.println("OBS 5 lockdb " + classLocks(lockdb(), "fp_t3"));
    System.out.println("OBS 5 reader " + q1(C, "select count(*) from fp_t3"));
    Future<String> fw = async(es, B, "update fp_t3 set v = v + 1 where id = 199");
    try { System.out.println("OBS 5 writer " + fw.get(5, TimeUnit.SECONDS)); } catch (TimeoutException e) { System.out.println("OBS 5 writer waits"); }
    A.rollback();
    System.out.println("OBS 5 writer end " + fw.get(60, TimeUnit.SECONDS));
    B.rollback();

    /* 6: the parent's delete checks the child class for writers */
    ex(A, "insert into fp_c values (2, 2)");
    Future<String> fd = async(es, B, "delete from fp_p where id = 3");
    try { System.out.println("OBS 6 parent delete " + fd.get(3, TimeUnit.SECONDS)); } catch (TimeoutException e) { System.out.println("OBS 6 parent delete waits"); }
    Future<String> fd2 = null;
    if (fd.isDone()) { B.rollback(); fd2 = async(es, B, "delete from fp_p where id = 2"); 
      try { System.out.println("OBS 6 referenced delete " + fd2.get(3, TimeUnit.SECONDS)); } catch (TimeoutException e) { System.out.println("OBS 6 referenced delete waits"); } }
    A.commit();
    System.out.println("OBS 6 end " + (fd2 != null ? fd2 : fd).get(60, TimeUnit.SECONDS));
    B.rollback();
    System.out.println("OBS 6 parents " + q1(C, "select count(*) from fp_p"));

    /* 7: a class name another transaction has not committed: the reader waits for the class, gives the lock back
     * at once (a non2pl entry) and asks again */
    ex(A, "create table fp_new (id int primary key)");
    Future<String> fn = es.submit(() -> { try { return "count " + q1(C, "select count(*) from fp_new"); } catch (SQLException e) { return "err " + e.getErrorCode(); } });
    Thread.sleep(1500);
    System.out.println("OBS 7 reader done before commit " + fn.isDone());
    A.commit();
    System.out.println("OBS 7 reader " + fn.get(60, TimeUnit.SECONDS));
    /* 7b: the consistency check of one class gives its class lock back before its transaction ends */
    System.out.println("OBS 7 count " + q1(A, "select count(*) from fp_t2"));
    Process p = new ProcessBuilder("cubrid", "checkdb", "-C", db, "fp_t2").redirectErrorStream(true).start();
    p.getOutputStream().close();
    try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) { while (r.readLine() != null) { } }
    System.out.println("OBS 7 checkdb rc " + p.waitFor());
    A.commit();
    try (PrintWriter w = new PrintWriter("lockdb-classes.txt")) {
      Connection H = open(false);
      for (String t : new String[] {"fp_t1", "fp_t2", "fp_t3", "fp_p", "fp_c", "fp_new"}) q1(H, "select count(*) from " + t);
      w.print(lockdb());
      H.rollback(); H.close();
    }
    /* 8: nothing is left locked */
    A.close(); B.close(); C.close();
    Thread.sleep(500);
    System.out.println("TRACE END");
    es.shutdownNow();
    System.out.println("DONE");
  }
}
