/* ws-719 CDC probe: public cubrid_log_* API only, so one source runs against develop and fold.
 * usage: cdcprobe <mode> <host> <port> <db> <user> <password> [arg]
 *   login            connect, print rc, finalize
 *   extract <t0>     connect, find_lsa(t0), extract until no item twice, print items without LSA/time/tranid
 *   hold <secs>      connect, find_lsa(now), sleep secs, extract once, print rc
 *   park             connect, find_lsa(now), print PARKED, sleep forever (killed from outside)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include "cubrid_log.h"

static const char *tag = "";

static void
print_items (CUBRID_LOG_ITEM * it)
{
  for (; it != NULL; it = it->next)
    {
      switch (it->data_item_type)
	{
	case 0:
	  printf ("OBS %s item user=%s DDL ddl_type=%d object_type=%d stmt=%.*s\n", tag, it->user,
		  it->data_item.ddl.ddl_type, it->data_item.ddl.object_type, it->data_item.ddl.statement_length,
		  it->data_item.ddl.statement ? it->data_item.ddl.statement : "");
	  break;
	case 1:
	  {
	    DML *d = &it->data_item.dml;
	    int i;
	    printf ("OBS %s item user=%s DML dml_type=%d changed=%d cond=%d", tag, it->user, d->dml_type,
		    d->num_changed_column, d->num_cond_column);
	    for (i = 0; i < d->num_changed_column; i++)
	      {
		printf (" c%d:len%d", d->changed_column_index[i], d->changed_column_data_len[i]);
	      }
	    for (i = 0; i < d->num_cond_column; i++)
	      {
		printf (" k%d:len%d", d->cond_column_index[i], d->cond_column_data_len[i]);
	      }
	    printf ("\n");
	  }
	  break;
	case 2:
	  printf ("OBS %s item user=%s DCL dcl_type=%d\n", tag, it->user, it->data_item.dcl.dcl_type);
	  break;
	case 3:
	  printf ("OBS %s item user=%s TIMER\n", tag, it->user);
	  break;
	default:
	  printf ("OBS %s item type=%d\n", tag, it->data_item_type);
	}
    }
}

int
main (int argc, char *argv[])
{
  char *mode, *host, *db, *user, *pw;
  int port, rc, list_size = 0;
  uint64_t lsa = 0;
  time_t t;
  CUBRID_LOG_ITEM *items = NULL;

  if (argc < 7)
    {
      fprintf (stderr, "usage\n");
      return 2;
    }
  mode = argv[1];
  host = argv[2];
  port = atoi (argv[3]);
  db = argv[4];
  user = argv[5];
  pw = argv[6];
  tag = getenv ("TAG") ? getenv ("TAG") : mode;
  setvbuf (stdout, NULL, _IONBF, 0);

  if (getenv ("TRACE"))
    {
      rc = cubrid_log_set_tracelog (getenv ("TRACE"), 1, 10);
      fprintf (stderr, "set_tracelog rc=%d\n", rc);
    }
  if (getenv ("EXTRACTION_TIMEOUT"))
    {
      rc = cubrid_log_set_extraction_timeout (atoi (getenv ("EXTRACTION_TIMEOUT")));
      printf ("OBS %s set_extraction_timeout rc=%d\n", tag, rc);
    }
  if (getenv ("CONNECTION_TIMEOUT"))
    {
      rc = cubrid_log_set_connection_timeout (atoi (getenv ("CONNECTION_TIMEOUT")));
      printf ("OBS %s set_connection_timeout rc=%d\n", tag, rc);
    }

  rc = cubrid_log_connect_server (host, port, db, user, pw);
  printf ("OBS %s connect rc=%d\n", tag, rc);
  if (rc != CUBRID_LOG_SUCCESS)
    {
      return 0;
    }

  if (strcmp (mode, "login") == 0)
    {
      rc = cubrid_log_finalize ();
      printf ("OBS %s finalize rc=%d\n", tag, rc);
      return 0;
    }

  t = (strcmp (mode, "extract") == 0 && argc > 7) ? (time_t) atoll (argv[7]) : time (NULL);
  rc = cubrid_log_find_lsa (&t, &lsa);
  printf ("OBS %s find_lsa rc=%d\n", tag, rc);
  if (rc < 0)
    {
      return 0;
    }

  if (strcmp (mode, "park") == 0)
    {
      printf ("PARKED\n");
      for (;;)
	{
	  pause ();
	}
    }

  if (strcmp (mode, "hold") == 0)
    {
      sleep (argc > 7 ? atoi (argv[7]) : 5);
      rc = cubrid_log_extract (&lsa, &items, &list_size);
      printf ("OBS %s extract rc=%d\n", tag, rc);
      if (rc >= 0 && items != NULL)
	{
	  cubrid_log_clear_log_item (items);
	}
      rc = cubrid_log_finalize ();
      printf ("OBS %s finalize rc=%d\n", tag, rc);
      return 0;
    }

  /* extract */
  {
    int empty = 0, rounds = 0;
    while (empty < 2 && rounds < 50)
      {
	rounds++;
	items = NULL;
	list_size = 0;
	rc = cubrid_log_extract (&lsa, &items, &list_size);
	if (rc == CUBRID_LOG_SUCCESS_WITH_NO_LOGITEM || rc == CUBRID_LOG_EXTRACTION_TIMEOUT)
	  {
	    printf ("OBS %s extract rc=%d\n", tag, rc);
	    empty++;
	    continue;
	  }
	if (rc < 0)
	  {
	    printf ("OBS %s extract rc=%d\n", tag, rc);
	    break;
	  }
	print_items (items);
	cubrid_log_clear_log_item (items);
      }
  }
  rc = cubrid_log_finalize ();
  printf ("OBS %s finalize rc=%d\n", tag, rc);
  return 0;
}
