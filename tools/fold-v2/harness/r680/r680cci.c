/* r680cci <go-file> <url>...: as R680Jdbc, through CCI */
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "cas_cci.h"

static void
who (const char *round, int i, int con)
{
  T_CCI_ERROR err;
  int req = cci_prepare (con, "SELECT n FROM whoami", 0, &err);
  if (req < 0)
    {
      printf ("%s %d ERR %d %s\n", round, i, err.err_code, err.err_msg);
      return;
    }
  int r = cci_execute (req, 0, 0, &err);
  if (r < 0)
    {
      printf ("%s %d ERR %d %s\n", round, i, err.err_code, err.err_msg);
      cci_close_req_handle (req);
      return;
    }
  char *v = NULL;
  int ind;
  if (cci_cursor (req, 1, CCI_CURSOR_FIRST, &err) < 0 || cci_fetch (req, &err) < 0
      || cci_get_data (req, 1, CCI_A_TYPE_STR, &v, &ind) < 0)
    {
      printf ("%s %d ERR %d %s\n", round, i, err.err_code, err.err_msg);
    }
  else
    {
      printf ("%s %d %s\n", round, i, v);
    }
  cci_close_req_handle (req);
}

int
main (int argc, char **argv)
{
  int con[8];
  T_CCI_ERROR err;
  for (int i = 2; i < argc && i < 10; i++)
    {
      con[i - 2] = cci_connect_with_url_ex (argv[i], (char *) "dba", (char *) "", &err);
      if (con[i - 2] < 0)
	{
	  printf ("connect %d ERR %d %s\n", i - 1, err.err_code, err.err_msg);
	  return 1;
	}
      cci_set_autocommit (con[i - 2], CCI_AUTOCOMMIT_TRUE);
      who ("before", i - 1, con[i - 2]);
    }
  printf ("idle\n");
  fflush (stdout);
  for (int t = 0; t < 1200 && access (argv[1], F_OK) != 0; t++)
    {
      usleep (100000);
    }
  for (int i = 2; i < argc && i < 10; i++)
    {
      who ("after", i - 1, con[i - 2]);
      cci_disconnect (con[i - 2], &err);
    }
  return 0;
}
