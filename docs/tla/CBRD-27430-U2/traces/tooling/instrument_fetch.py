#!/usr/bin/env python3
# instrument_fetch.py <worktree>: TLATRACE events of docs/tla/CBRD-27430-U2 UnloadFetch (adds lines only)
import sys
P = sys.argv[1] + '/src/executables/unload_object.c'
s = open(P).read()
def at(anchor, add, where='after', n=1):
    global s
    assert s.count(anchor) == n, (s.count(anchor), anchor[:90])
    s = s.replace(anchor, anchor + add if where == 'after' else add + anchor)

# the tracer: one mutex orders the events; an event is logged inside the lock section of its action
at('''static UNLD_RUN_TLS cubthread::entry * unload_Fetcher_entry = NULL;
''', r'''#include <mutex>
#include <stdarg.h>
/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-U2 UnloadFetch, into $CUBRID_TLA_TRACE_FILE */
static void
tlaf (const char *fmt, ...)
{
  static std::mutex mtx;
  static unsigned long long seq = 0;
  static FILE *fp = NULL;
  const char *path = getenv ("CUBRID_TLA_TRACE_FILE");
  va_list ap;
  if (path == NULL)
    {
      return;
    }
  std::lock_guard<std::mutex> lock (mtx);
  if (fp == NULL)
    {
      fp = fopen (path, "a");
    }
  if (fp == NULL)
    {
      return;
    }
  fprintf (fp, "TLATRACE seq=%llu ", ++seq);
  va_start (ap, fmt);
  vfprintf (fp, fmt, ap);
  va_end (ap);
  fputc ('\n', fp);
  fflush (fp);
}
static int tlaf_fetcher (void);
''')
# FAdd, FAddCheck, FAddWake (copyarea_list::add, fetchers only)
at('''    UNIT_TEST_STEP ("fetch.l.add");
    pthread_mutex_lock (&m_cs_lock);
''', '''#if defined (SERVER_MODE)
    if (tlaf_fetcher () >= 0)
      {
	tlaf ("a=FAdd p=f f=%d out=%s", tlaf_fetcher (), error_occurred ? "drop" : m_max <= m_used ? "full" : "link");
      }
#endif
''')
at('''	pthread_mutex_lock (&m_cs_lock);
	while (m_max / 2 < m_used && !error_occurred)
	  {
	    pthread_cond_wait (&m_not_full, &m_cs_lock);
	  }
''', '''	if (tlaf_fetcher () >= 0)
	  {
	    tlaf ("a=FAddCheck p=f f=%d out=%s", tlaf_fetcher (), error_occurred ? "drop" : m_max / 2 < m_used ? "sleep"
		  : "link");
	  }
	while (m_max / 2 < m_used && !error_occurred)
	  {
	    pthread_cond_wait (&m_not_full, &m_cs_lock);
	    if (tlaf_fetcher () >= 0)
	      {
		tlaf ("a=FAddWake p=f f=%d", tlaf_fetcher ());
		tlaf ("a=FAddCheck p=f f=%d out=%s", tlaf_fetcher (), error_occurred ? "drop" : m_max / 2 < m_used ? "sleep"
		      : "link");
	      }
	  }
''', where='replace_inner') if False else None
s = s.replace('''	pthread_mutex_lock (&m_cs_lock);
	while (m_max / 2 < m_used && !error_occurred)
	  {
	    pthread_cond_wait (&m_not_full, &m_cs_lock);
	  }
''', '''	pthread_mutex_lock (&m_cs_lock);
#if defined (SERVER_MODE)
	if (tlaf_fetcher () >= 0)
	  {
	    tlaf ("a=FAddCheck p=f f=%d out=%s", tlaf_fetcher (), error_occurred ? "drop" : m_max / 2 < m_used ? "sleep"
		  : "link");
	  }
#endif
	while (m_max / 2 < m_used && !error_occurred)
	  {
	    pthread_cond_wait (&m_not_full, &m_cs_lock);
#if defined (SERVER_MODE)
	    if (tlaf_fetcher () >= 0)
	      {
		tlaf ("a=FAddWake p=f f=%d", tlaf_fetcher ());
		tlaf ("a=FAddCheck p=f f=%d out=%s", tlaf_fetcher (), error_occurred ? "drop" : m_max / 2 < m_used ? "sleep"
		      : "link");
	      }
#endif
	  }
''', 1)
assert 'a=FAddWake' in s
# FFetch (unload_fetch_part on a fetcher)
at('''  OID_SET_NULL (&last_oid);

  if (!g_multi_thread_mode)''', '''  int tlaf_dropped = 0;
''', where='before')
at('''	  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_INTERRUPTED, 0);
	  error = ER_FAILED;
	}
''', '''#if defined (SERVER_MODE)
      if (unload_Fetcher_entry != NULL)
	{
	  tlaf ("a=FFetch p=f f=%d out=%s", tlaf_fetcher (), error != NO_ERROR ? "err" : fetch_area != NULL ? "add" : "none");
	}
#endif
''')
at('''		      if (error == ER_FAILED)
			{
			  /* another thread failed and reports its own error: the unload fails, stop fetching */
			  error = NO_ERROR;''', '''
			  tlaf_dropped = 1;''')
at('''  if (desc_obj)
    {
      desc_free (desc_obj);
    }

  if (error != NO_ERROR)
    {
      UNIT_TEST_STEP ("unload.s.sfail");''', '''#if defined (SERVER_MODE)
  if (unload_Fetcher_entry != NULL && error == NO_ERROR && !tlaf_dropped)
    {
      tlaf ("a=FTest p=f f=%d out=end", tlaf_fetcher ());
    }
#endif
''', where='before')
at('''      UNIT_TEST_STEP ("unload.s.fetching");
''', '''#if defined (SERVER_MODE)
      if (unload_Fetcher_entry != NULL)
	{
	  tlaf ("a=FTest p=f f=%d out=go", tlaf_fetcher ());
	}
#endif
''')
# the fetcher thread
at('''	  tran_assigned = true;
''', '''	  tlaf ("a=FAssign p=f f=%d out=ok", slot->idx);
''')
at('''	  error = (er_errid () != NO_ERROR) ? er_errid () : ER_FAILED;
	}
      else''', '''	  tlaf ("a=FAssign p=f f=%d out=fail", slot->idx);
''', where='before')
at('''	    : xlogtb_import_mvcc_snapshot (entry_p, unload_Fetchers.snapshot_tran_index, unload_Fetchers.snapshot_trid);
''', '''	  tlaf ("a=FImport p=f f=%d out=%s", slot->idx, slot->import_error == NO_ERROR ? "ok" : "fail");
''')
at('''  unload_Fetchers.nstarted++;
  pthread_cond_broadcast (&unload_Fetchers.cond);
  /* each wait''', '''  tlaf ("a=FStarted p=f f=%d", slot->idx);
''', where='before')
at('''      if (unload_Fetchers.quit)
	{
	  pthread_mutex_unlock (&unload_Fetchers.mtx);
	  break;
	}''', '''      tlaf ("a=FWait p=f f=%d out=%s", slot->idx, unload_Fetchers.quit ? "quit"
	    : slot->idx >= unload_Fetchers.nactive ? "skip" : "job");
''', where='before')
at('''      if (--unload_Fetchers.nbusy == 0)''', '''      tlaf ("a=FReport p=f f=%d", slot->idx);
''', where='before')
at('''  UNIT_TEST_STEP ("fetch.f.exit");
''', '''  tlaf ("a=FExit p=f f=%d", slot->idx);
''')
# the session's thread
at('''    : log_export_mvcc_snapshot (&unload_Fetchers.snapshot_tran_index, &unload_Fetchers.snapshot_trid);
''', '''  tlaf ("a=SExport p=s out=%s", error == NO_ERROR ? "ok" : "fail");
''')
at('''      UNIT_TEST_STEP ("fetch.p.create");
''', '''      tlaf ("a=SCreate p=s");
''')
at('''  UNIT_TEST_STEP ("fetch.p.startwait");
''', '''  int tlaf_created = i;
''', where='before')
at('''  for (i = 0; i < nfetchers && import_error == NO_ERROR; i++)
    {
      import_error = unload_Fetchers.slots[i].import_error;
    }
''', '''  tlaf ("a=SStartWait p=s out=%s", import_error != NO_ERROR ? "end" : (error != NO_ERROR || tlaf_created < nfetchers)
	? "fallback" : "plan");
''')
at('''  unload_Fetchers.job++;
''', '''  tlaf ("a=SPlan p=s n=%d", nfetchers);
''')
at('''  while (unload_Fetchers.nbusy > 0)
    {
      pthread_cond_wait (&unload_Fetchers.cond, &unload_Fetchers.mtx);
    }
''', '''  tlaf ("a=SBusyWait p=s kept=%d", unload_Fetchers.fetch_error != NO_ERROR ? 1 : 0);
''')
s = s.replace('''    else
      {
	unload_fetcher (fetch_type);
      }
''', '''    else
      {
	tlaf ("a=SPlan p=s n=1");
	unload_fetcher (fetch_type);
	tlaf ("a=SSelf p=s err=%d", error_occurred ? 1 : 0);
      }
''', 1)
at('''      UNIT_TEST_STEP ("unload.s.leave");
''', '''#if defined (SERVER_MODE)
      tlaf ("a=SClassEnd p=s");
#endif
''')
at('''  UNIT_TEST_STEP ("fetch.p.stop");
  pthread_mutex_lock (&unload_Fetchers.mtx);
  unload_Fetchers.quit = true;
''', '''  tlaf ("a=SStop p=s");
''')
at('''  pthread_cond_destroy (&unload_Fetchers.cond);
  pthread_mutex_destroy (&unload_Fetchers.mtx);
  if (unload_Fetchers.fetch_error_msg != NULL)''', '''  tlaf ("a=SJoin p=s");
''', where='before')
# the fetcher's slot, for the list's events
at('''/*
 * unload_fetch_all_on_fetcher () -''', '''static int
tlaf_fetcher (void)
{
  for (int k = 0; unload_Fetcher_entry != NULL && k < unload_Fetchers.nfetchers; k++)
    {
      if (unload_Fetchers.slots[k].tid == pthread_self ())
	{
	  return k;
	}
    }
  return -1;
}

''', where='before')
open(P, 'w').write(s)
print('ok')
