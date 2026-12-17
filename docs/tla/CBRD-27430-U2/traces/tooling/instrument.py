#!/usr/bin/env python3
# instrument.py <main worktree> <scratch worktree>: TLATRACE events for docs/tla/CBRD-27430-U2 (adds lines only)
import sys
M, T = sys.argv[1] + '/src/executables/', sys.argv[2] + '/src/executables/'
def once(s, a, b, n=1):
    assert s.count(a) == n, (s.count(a), a[:80]); return s.replace(a, a + b) if b.startswith('\x00') else s.replace(a, b)
def after(s, a, add, n=1):
    assert s.count(a) == n, (s.count(a), a[:80]); return s.replace(a, a + add)
def before(s, a, add, n=1):
    assert s.count(a) == n, (s.count(a), a[:80]); return s.replace(a, add + a)

c = open(M + 'unload_object.c').read()
c = after(c, '#define GAUGE_INTERVAL\t1\n', r'''
/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-U2, events into $CUBRID_TLA_TRACE_FILE */
#include <stdarg.h>
static pthread_mutex_t tla_Mutex = PTHREAD_MUTEX_INITIALIZER;
thread_local int tla_Who = 0;	/* 0 the session's thread, n extractor n, -1 the writer */
thread_local int tla_Row = 0;	/* 1 a row before an area's last, 2 the last row, 3 a joined extractor's rest */
thread_local int tla_Queued = 0;
void
tla_lock (void)
{
  pthread_mutex_lock (&tla_Mutex);
}

void
tla_unlock (void)
{
  pthread_mutex_unlock (&tla_Mutex);
}

/* the caller holds tla_lock () when the event must be one step with a flag it reads or writes */
void
tla_trace (bool locked, const char *fmt, ...)
{
  static UINT64 seq = 0;
  static FILE *fp = NULL;
  char body[256], who[16];
  va_list ap;
  const char *path = getenv ("CUBRID_TLA_TRACE_FILE");

  if (path == NULL)
    {
      return;
    }
  va_start (ap, fmt);
  vsnprintf (body, sizeof (body), fmt, ap);
  va_end (ap);
  if (tla_Who > 0)
    {
      snprintf (who, sizeof (who), "e%d", tla_Who);
    }
  else
    {
      snprintf (who, sizeof (who), "%s", tla_Who == 0 ? "s" : "w");
    }
  if (!locked)
    {
      tla_lock ();
    }
  if (fp == NULL)
    {
      fp = fopen (path, "a");
    }
  if (fp != NULL)
    {
      fprintf (fp, "TLATRACE seq=%llu p=%s %s\n", (unsigned long long) ++seq, who, body);
      fflush (fp);
    }
  if (!locked)
    {
      tla_unlock ();
    }
}

/* CUBRID_TLA_FAULT=<what>:<n>: the n-th <what> fails */
bool
tla_fault (const char *what)
{
  static int count = 0;
  const char *f = getenv ("CUBRID_TLA_FAULT");
  size_t len = strlen (what);
  bool hit;

  if (f == NULL || strncmp (f, what, len) != 0 || f[len] != ':')
    {
      return false;
    }
  tla_lock ();
  hit = ++count == atoi (f + len + 1);
  tla_unlock ();
  return hit;
}
''')
c = after(c, '''    m_used++;
''', '''    tla_trace (false, "a=SAdd");
''')
c = after(c, '''	    m_tail = NULL;
	  }
	m_used--;
	if (m_used == m_max / 2)
	  {
	    pthread_cond_broadcast (&m_not_full);
	  }
      }
''', '''    if (tla_Who > 0)
      {
	tla_trace (false, "a=EGet out=%s", pt != NULL ? "got" : "empty");
      }
''')
c = after(c, '''    bool full = (m_max <= m_used);
''', '''    if (full)
      {
	tla_trace (false, "a=SSelf");
      }
''')
# extractor loop: the locked read decides; the loop's own reads only agree with it later
c = after(c, '''      while (UNIT_TEST_STEP ("unload.e.loop"), extractor_thread_proc_terminate == false)
	{
''', '''	  tla_lock ();
	  if (extractor_thread_proc_terminate)
	    {
	      tla_trace (true, "a=ELoop out=drain");
	      tla_drain = 1;
	      tla_unlock ();
	      break;
	    }
	  tla_trace (true, "a=ELoop out=get");
	  tla_unlock ();
''')
c = before(c, '''      while (UNIT_TEST_STEP ("unload.e.loop"), extractor_thread_proc_terminate == false)
	{
''', '''      int tla_drain = 0;
      tla_Who = parg->thread_idx + 1;
''')
c = after(c, '''	  else if (UNIT_TEST_STEP ("unload.e.recheck"), extractor_thread_proc_terminate == false)
	    {
''', '''	      tla_lock ();
	      if (extractor_thread_proc_terminate)
		{
		  tla_trace (true, "a=ERecheck out=loop");
		  tla_unlock ();
		  continue;
		}
	      tla_trace (true, "a=ERecheck out=wait");
	      tla_unlock ();
''')
c = after(c, '''	      g_uci->signaled = false;
''', '''	      tla_trace (false, "a=EWake");
''')
c = after(c, '''	      TIMER_END ((g_sampling_records >= 0), &(parg->wi_get_list));
	    }
''', '''	  else
	    {
	      tla_trace (false, "a=ERecheck out=loop");
	    }
''')
c = before(c, '''      UNIT_TEST_STEP ("unload.e.drain");
      node = g_uci->cparea_lst_ref->get ();
      while (node)
''', '''      if (!tla_drain && thr_ret == NO_ERROR)
	{
	  tla_trace (false, "a=ELoop out=drain");
	}
''')
# both thread ends: the flag write and the exit event under the trace lock, before the code's own (which wakes the
# waiters under the queue's lock, a lock the enqueue holds while it traces)
c = before(c, '''  UNIT_TEST_STEP ("unload.e.exit");
''', '''  tla_lock ();
  if (thr_ret != NO_ERROR)
    {
      error_occurred = true;
    }
  tla_trace (true, "a=EExit err=%d", thr_ret != NO_ERROR);
  tla_unlock ();
''')
c = before(c, '''  UNIT_TEST_STEP ("unload.w.exit");
''', '''  tla_lock ();
  if (thr_ret != NO_ERROR)
    {
      error_occurred = true;
    }
  tla_trace (true, "a=WExit err=%d", thr_ret != NO_ERROR);
  tla_unlock ();
''')
# writer loop
c = after(c, '''  while (UNIT_TEST_STEP ("unload.w.loop"), writer_thread_proc_terminate == false)
    {
''', '''      tla_lock ();
      if (writer_thread_proc_terminate)
	{
	  tla_trace (true, "a=WLoop out=final");
	  tla_final = 1;
	  tla_unlock ();
	  break;
	}
      tla_trace (true, "a=WLoop out=flush");
      tla_unlock ();
''')
c = after(c, '''      wait_write_blk_queue (&writer_thread_proc_terminate);
''', '''      tla_trace (false, "a=WWait");
''')
c = before(c, '''  while (UNIT_TEST_STEP ("unload.w.loop"), writer_thread_proc_terminate == false)
    {
''', '''  int tla_final = 0;
  tla_Who = -1;
''')
c = before(c, '''  if (thr_ret == NO_ERROR)
    {
      ret = flushing_write_blk_queue ();
''', '''  if (!tla_final && thr_ret == NO_ERROR)
    {
      tla_trace (false, "a=WLoop out=final");
    }
''')
# printer
c = before(c, '''  for (i = 0; i < mobjs->num_objs; ++i)
    {
      UNIT_TEST_STEP ("unload.p.row");
      /*
       * Process all objects for a requested class, but''', '''  if (tla_Who > 0 && tla_fault ("eprint"))
    {
      tla_trace (false, "a=EPrint ok=0");
      return ER_FAILED;
    }
  if (tla_Who == 0 && g_multi_thread_mode && tla_fault ("sprint"))
    {
      tla_trace (false, "a=SSelfPrint ok=0");
      return ER_FAILED;
    }

''')
c = before(c, '''	      error = text_print_request_flush (obj_out, false);
''', '''	      if (tla_Who >= 0 && g_multi_thread_mode)
		{
		  tla_Row = (i == mobjs->num_objs - 1) ? 2 : 1;
		  tla_Queued = 0;
		  if (tla_Row == 2)
		    {
		      tla_trace (false, "a=%s ok=1", tla_Who > 0 ? "EPrint" : "SSelfPrint");
		    }
		}
''')
c = after(c, '''	      error = text_print_request_flush (obj_out, false);
''', '''	      if (tla_Who >= 0 && g_multi_thread_mode)
		{
		  if (error != NO_ERROR)
		    {
		      tla_trace (false, "a=%s%s out=giveup", tla_Who > 0 ? "E" : "SSelf", tla_Row == 2 ? "Enq" : "FlushMid");
		    }
		  else if (tla_Row == 2 && !tla_Queued)
		    {
		      tla_trace (false, "a=%s out=keep", tla_Who > 0 ? "EEnq" : "SSelfEnq");
		    }
		  tla_Row = 0;
		}
''')
# fetcher
c = after(c, '''  while ((UNIT_TEST_STEP ("unload.s.fetch"), nobjects != nfetched) && (error_occurred == false))
    {
''', '''      tla_lock ();
      if (error_occurred)
	{
	  if (g_multi_thread_mode)
	    {
	      tla_trace (true, "a=SFetchTest out=term");
	    }
	  tla_end = 1;
	  tla_unlock ();
	  break;
	}
      if (g_multi_thread_mode)
	{
	  tla_trace (true, "a=SFetchTest out=go");
	}
      tla_unlock ();
''')
c = before(c, '''  while ((UNIT_TEST_STEP ("unload.s.fetch"), nobjects != nfetched) && (error_occurred == false))
    {
''', '''  int tla_end = 0, tla_self = 0;
''')
c = after(c, '''      TIMER_END ((g_sampling_records >= 0), wi_fetch);
''', '''      if (g_multi_thread_mode && error == NO_ERROR && fetch_area != NULL && tla_fault ("fetch"))
	{
	  locator_free_copy_area (fetch_area);
	  fetch_area = NULL;
	  error = ER_FAILED;
	}
      if (g_multi_thread_mode && error == NO_ERROR)
	{
	  tla_trace (false, "a=SFetch out=%s", fetch_area != NULL ? "add" : "none");
	  tla_end = fetch_area == NULL;
	}
''')
c = after(c, '''		  error = (desc_obj == NULL) ? ER_FAILED : unload_printer (fetch_area, desc_obj, obj_out);
''', '''		  tla_self = error != NO_ERROR;
''')
c = after(c, '''		  g_uci->signaled = true;
''', '''		  tla_trace (false, "a=SSignal");
''')
c = before(c, '''  if (desc_obj)
    {
      desc_free (desc_obj);
    }

  if (error != NO_ERROR)
    {
      UNIT_TEST_STEP ("unload.s.sfail");
      error_occurred = true;
    }

  return error;''', '''  if (g_multi_thread_mode && !tla_end && error == NO_ERROR)
    {
      tla_trace (false, "a=SFetchTest out=term");
    }
  tla_lock ();
  if (g_multi_thread_mode && error != NO_ERROR)
    {
      tla_trace (true, tla_self ? "a=SSelfFail" : "a=SFetch out=err");
    }
''')
c = after(c, '''  if (desc_obj)
    {
      desc_free (desc_obj);
    }

  if (error != NO_ERROR)
    {
      UNIT_TEST_STEP ("unload.s.sfail");
      error_occurred = true;
    }
''', '''  tla_unlock ();
''')
# process_class
c = before(c, '''	  if (!UNIT_TEST_CHOICE ("unload.create", &server_threads[i], true)
''', '''	  if (tla_fault ("create"))
	    {
	      tla_lock ();
	      error_occurred = true;
	      tla_trace (true, "a=SCreateFail");
	      tla_unlock ();
	      server_threads[i].fatal = true;
	      break;
	    }
	  tla_trace (false, "a=SCreate e=e%d", i + 1);
''')
c = before(c, '''      if (!UNIT_TEST_CHOICE ("unload.wcreate", &server_threads[nthreads], true)
''', '''      if (i == nthreads)
	{
	  tla_trace (false, "a=SCreated");
	}
      if (tla_fault ("wcreate"))
	{
	  tla_lock ();
	  error_occurred = true;
	  tla_trace (true, "a=SCreateWriter ok=0");
	  tla_unlock ();
	  server_threads[nthreads].fatal = true;
	}
      else if ((tla_trace (false, "a=SCreateWriter ok=1"), true))
''')
c = before(c, '''      extractor_thread_proc_terminate = true;

      UNIT_TEST_STEP ("unload.s.bcast");''', '''      tla_lock ();
      tla_trace (true, "a=STerm");
''')
c = after(c, '''      extractor_thread_proc_terminate = true;
''', '''      tla_unlock ();
''', 1) if c.count('''      extractor_thread_proc_terminate = true;
''') == 1 else c
c = after(c, '''      unld_cls_info.broadcasted = true;
''', '''      tla_trace (false, "a=SBroadcast");
''')
c = after(c, '''	  pthread_join (g_thr_param[i].tid, &retval);
''', '''	  tla_trace (false, "a=SJoin e=e%d", i + 1);
	  bool tla_rest = g_thr_param[i].text_output.head_ptr != NULL && g_thr_param[i].text_output.head_ptr->count > 0;
	  tla_Row = 3;
''')
c = after(c, '''	  if ((_err = text_print_request_flush (&(g_thr_param[i].text_output), true)) != NO_ERROR)
	    {
	      error = _err;
	    }
''', '''	  tla_Row = 0;
	  if (tla_rest && _err != NO_ERROR)
	    {
	      tla_trace (false, "a=SRest out=drop");
	    }
	  tla_trace (false, "a=SRest out=none");
''')
c = before(c, '''      if (text_print_request_flush (unld_cls_info.session_out, true) != NO_ERROR)
	{
	  error = ER_FAILED;
''', '''      tla_Row = 4;
''')
c = after(c, '''      if (text_print_request_flush (unld_cls_info.session_out, true) != NO_ERROR)
	{
	  error = ER_FAILED;
''', '''	  tla_trace (false, "a=SSelfRest out=drop");
''')
c = before(c, '''      writer_thread_proc_terminate = true;
      wake_up_write_blk_queue ();''', '''      tla_Row = 0;
      tla_lock ();
      tla_trace (true, "a=SWriterTerm");
''')
c = after(c, '''      writer_thread_proc_terminate = true;
''', '''      tla_unlock ();
''')
c = after(c, '''	  pthread_join (server_threads[nthreads].tid, &retval);
	}
''', '''      tla_trace (false, "a=SJoinWriter");
      tla_trace (false, "a=SLeave");
''')
open(T + 'unload_object.c', 'w').write(c)

c = open(M + 'unload_object_file.c').read()
c = before(c, 'UNLD_VAR (volatile bool error_occurred = false);', '''extern thread_local int tla_Who, tla_Row, tla_Queued;
extern void tla_trace (bool locked, const char *fmt, ...);
extern bool tla_fault (const char *what);
''')
c = after(c, '''    assert (m_q_blk[m_rear] == NULL);
    m_q_blk[m_rear] = tout;
''', '''    if (tla_Who > 0 && tla_Row != 0)
      {
	tla_trace (false, "a=%s out=enq", tla_Row == 2 ? "EEnq" : "EFlushMid");
	tla_Queued = 1;
      }
    else if (tla_Who == 0 && tla_Row == 3)
      {
	tla_trace (false, "a=SRest out=enq");
      }
    else if (tla_Who == 0 && tla_Row == 4)
      {
	tla_trace (false, "a=SSelfRest out=enq");
      }
    else if (tla_Who == 0 && tla_Row != 0)
      {
	tla_trace (false, "a=%s out=enq", tla_Row == 2 ? "SSelfEnq" : "SSelfFlushMid");
	tla_Queued = 1;
      }
''')
c = after(c, '''    if (m_front == m_rear)
      {
''', '''	if (tla_Who == -1)
	  {
	    tla_trace (false, "a=WFlush out=empty");
	  }
''')
c = after(c, '''      if (write_object_file (head) != NO_ERROR)
	{
''', '''	  tla_trace (false, "a=WFlush out=err");
''')
c = before(c, '''      if (write_object_file (head) != NO_ERROR)
	{
''', '''      if (tla_fault ("wflush"))
	{
	  tla_trace (false, "a=WFlush out=err");
	  return -1;
	}
''')
c = before(c, '''
      head = c_write_blk_queue.dequeue ();
    }''', '''      tla_trace (false, "a=WFlush out=write");
''')
open(T + 'unload_object_file.c', 'w').write(c)
