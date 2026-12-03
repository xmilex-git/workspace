/* m650cci <port> <db> <alt port or -> - connects with altHosts=127.0.0.1:<alt>, runs SELECT 1.
 * Prints "OK <value>" or "ERR <cci code> <dbms code> <message>". */
#include <stdio.h>
#include <string.h>
#include "cas_cci.h"

int
main (int argc, char **argv)
{
  char url[512];
  T_CCI_ERROR e;
  int con, req, ind, v = 0, rc;

  if (argc < 4)
    return 2;
  memset (&e, 0, sizeof (e));
  if (strcmp (argv[3], "-") == 0)
    snprintf (url, sizeof (url), "cci:CUBRID:127.0.0.1:%s:%s:::?login_timeout=10000", argv[1], argv[2]);
  else
    snprintf (url, sizeof (url), "cci:CUBRID:127.0.0.1:%s:%s:::?login_timeout=10000&altHosts=127.0.0.1:%s", argv[1],
	      argv[2], argv[3]);
  con = cci_connect_with_url_ex (url, (char *) "dba", (char *) "", &e);
  if (con < 0)
    {
      printf ("ERR %d %d %s\n", con, e.err_code, e.err_msg);
      return 0;
    }
  req = cci_prepare (con, (char *) "SELECT 1", 0, &e);
  if (req < 0 || (rc = cci_execute (req, 0, 0, &e)) < 0 || (rc = cci_cursor (req, 1, CCI_CURSOR_FIRST, &e)) < 0
      || (rc = cci_fetch (req, &e)) < 0 || (rc = cci_get_data (req, 1, CCI_A_TYPE_INT, &v, &ind)) < 0)
    {
      printf ("ERR %d %d %s\n", req < 0 ? req : rc, e.err_code, e.err_msg);
    }
  else
    {
      printf ("OK %d\n", v);
    }
  cci_disconnect (con, &e);
  return 0;
}
