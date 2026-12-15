// Mem676 <host> <port> <db> <user> <mode>: #676 I8 smoke client.  Each mode prints lines "STEP <name> <result>".
//   soft  : SET @v, prepare many distinct statements until the session is reclaimed (APPL_SERVER_MAX_SIZE), then
//           read @v back and run a statement on a re-prepared handle: no error reaches the client.
//   hard  : one transaction inserts a row, then runs a statement whose parse tree passes APPL_SERVER_MAX_SIZE_HARD_LIMIT:
//           the statement fails with -1433, the insert is rolled back, the next statement runs, @v is kept.
//   refuse: (the server is at max_server_memory_size) prints the result of connect, execute and commit.
//   hold  : connects, inserts in an open transaction, waits for the file named by the 6th argument, then tries an
//           execute and a commit.
//   psize : runs a few statements and sleeps 5 s so that broker status can read the row.
//   idle, abandon : a statement and a commit, then waits for the file named by the 6th argument; idle goes on (its
//           yielded session is claimed warm), abandon exits and leaves its kept session to expire.
import java.sql.*;

public class Mem676 {
  static void step (String name, String result) { System.out.println ("STEP " + name + " " + result); System.out.flush (); }

  static String err (SQLException e) { return "ERR " + e.getErrorCode () + " " + e.getMessage ().replace ('\n', ' '); }

  static String bigInList (int n) {
    StringBuilder b = new StringBuilder ("select count(*) from dba.t676 where id in (");
    for (int i = 0; i < n; i++) { if (i > 0) b.append (','); b.append (i); }
    return b.append (')').toString ();
  }

  public static void main (String[] a) throws Exception {
    Class.forName ("cubrid.jdbc.driver.CUBRIDDriver");
    String url = "jdbc:cubrid:" + a[0] + ":" + a[1] + ":" + a[2] + ":::?connectTimeout=30";
    String mode = a[4];
    Connection c;
    try { c = DriverManager.getConnection (url, a[3], ""); step ("connect", "OK"); }
    catch (SQLException e) { step ("connect", err (e)); return; }
    Statement s = c.createStatement ();
    if (mode.equals ("refuse")) {
      try { s.execute ("select 1 from db_root"); step ("execute", "OK"); } catch (SQLException e) { step ("execute", err (e)); }
      try { c.commit (); step ("commit", "OK"); } catch (SQLException e) { step ("commit", err (e)); }
      c.close (); return;
    }
    c.setAutoCommit (false);
    s.execute ("set @v = 676"); c.commit ();
    if (mode.equals ("soft")) {
      PreparedStatement first = c.prepareStatement ("select count(*) from dba.t676 where id > ?");
      int errors = 0;
      for (int i = 0; i < 400; i++) {
        try {
          PreparedStatement p = c.prepareStatement ("select id, v, " + i + " as k" + i + " from dba.t676 where id = ? and v <> ?");
          p.setInt (1, i); p.setString (2, "x"); p.executeQuery ().close (); c.commit ();
        } catch (SQLException e) { errors++; step ("prepare" + i, err (e)); }
      }
      step ("prepare_errors", "" + errors);
      try { first.setInt (1, 0); ResultSet r = first.executeQuery (); r.next (); step ("first_handle", "OK " + r.getInt (1)); c.commit (); }
      catch (SQLException e) { step ("first_handle", err (e)); }
    } else if (mode.equals ("hard")) {
      s.execute ("insert into dba.t676 values (900001, 'hard')");
      try { ResultSet r = s.executeQuery (bigInList (Integer.parseInt (a[5]))); r.next (); step ("big", "OK " + r.getInt (1)); }
      catch (SQLException e) { step ("big", err (e)); }
      try { c.rollback (); } catch (SQLException e) { step ("rollback", err (e)); }
      try { ResultSet r = s.executeQuery ("select count(*) from dba.t676 where id = 900001"); r.next (); step ("insert_kept", "" + r.getInt (1)); c.commit (); }
      catch (SQLException e) { step ("insert_kept", err (e)); }
    } else if (mode.equals ("hold")) {
      s.execute ("delete from dba.t676 where id = 900002"); c.commit ();
      s.execute ("insert into dba.t676 values (900002, 'hold')");
      step ("holding", "OK");
      java.io.File f = new java.io.File (a[5]);
      for (int i = 0; i < 600 && !f.exists (); i++) Thread.sleep (100);
      try { s.execute ("select 1 from db_root"); step ("execute", "OK"); } catch (SQLException e) { step ("execute", err (e)); }
      try { c.commit (); step ("commit", "OK"); } catch (SQLException e) { step ("commit", err (e)); }
    } else if (mode.equals ("sqlfile")) {
      // one statement read from the file named by the 6th argument (a8: an expression 16383 levels deep)
      String sql = new String (java.nio.file.Files.readAllBytes (java.nio.file.Paths.get (a[5]))).trim ();
      if (sql.endsWith (";")) sql = sql.substring (0, sql.length () - 1);
      try { ResultSet r = s.executeQuery (sql); r.next (); step ("sqlfile", "OK " + r.getString (1)); c.commit (); }
      catch (SQLException e) { step ("sqlfile", err (e)); }
    } else if (mode.equals ("idle") || mode.equals ("abandon")) {
      // a yield (broker reset) comes while the session is idle; idle then runs a statement (a warm claim),
      // abandon leaves its kept session to the session control daemon
      s.executeQuery ("select count(*) from dba.t676").close (); c.commit ();
      step ("ready", "OK");
      java.io.File f = new java.io.File (a[5]);
      for (int i = 0; i < 600 && !f.exists (); i++) Thread.sleep (100);
      if (mode.equals ("abandon")) { step ("abandoned", "OK"); System.exit (0); }
    } else if (mode.equals ("psize")) {
      for (int i = 0; i < 20; i++) { s.executeQuery ("select count(*) from dba.t676 where id > " + i).close (); }
      c.commit ();
      step ("ran", "OK");
      Thread.sleep (5000);
    }
    try { ResultSet r = s.executeQuery ("select @v"); r.next (); step ("session_var", r.getString (1)); c.commit (); }
    catch (SQLException e) { step ("session_var", err (e)); }
    c.close ();
  }
}
