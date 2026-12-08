#!/usr/bin/env python3
# instrument.py <scratch worktree>: TLATRACE events for docs/tla/CBRD-27430-files (ToolFiles), map ticket #693.
# Adds lines only, to src/broker/cas_csql.cpp of a scratch worktree at the sha the traces are recorded for.
# Events, all written under the wire's mutex (the final SEndR after the utility's threads were joined):
#   Begin k=op|wr|out          the thread holds the wire's mutex for a frame of that kind
#   Head out=mid|fail          the frame starts, or the connection was given up and carries no further frame
#   Body out=sent|fail         the frame went out, or the send failed (the tool is gone)
#   AbandonSend                the send was given up at the interrupt
#   Wait res=ok|err            the answer was read: the operation's result
#   Eof                        the connection ended before the answer
#   Abandon                    the wait was given up at the interrupt
#   SEndR closed=0|1           the request is over; the session's connection is closed after it
# p=S the session's thread, p=W a thread it started (the writer: the extractors send nothing).
# Faults and probes of a run, by the server's environment (no debugger is attached to the server):
#   CUBRID_TLA_W_DELAY_MS=<ms>   a frame of a thread the session's thread started waits before it begins
#   CUBRID_TLA_INTR_MS=<ms>      the request's transaction is interrupted that long after the first such delay began
#                                (an interrupt with the connection left open: killtran also shuts its read side down)
#   CUBRID_TLA_PROBE_FILE=<file> before the server's first file operation the session's thread sends the
#                                operations the file lists ("<op> <arg1> <path>" a line) and writes each answer as
#                                a TLAPROBE line: what the tool does for an operation its command line did not ask for
import sys

P = sys.argv[1] + '/src/broker/cas_csql.cpp'
s = open(P).read()


def after(a, add, n=1):
    global s
    assert s.count(a) == n, (s.count(a), a[:80])
    s = s.replace(a, a + add)


def before(a, add, n=1):
    global s
    assert s.count(a) == n, (s.count(a), a[:80])
    s = s.replace(a, add + a)


after('''static thread_local csql_tool_wire *csql_Wire = nullptr;
''', r'''
/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-files, events into $CUBRID_TLA_TRACE_FILE */
#include <stdarg.h>
#include <atomic>
static std::mutex tla_Mutex;
static thread_local char tla_Who = 'S';
static thread_local bool tla_Intr = false;	/* the last csql_wire_wait () ended at the interrupt */
static void
tla_trace (const char *fmt, ...)
{
  static unsigned long long seq = 0;
  static FILE *fp = NULL;
  char body[PATH_MAX + 128];
  va_list ap;
  const char *path = getenv ("CUBRID_TLA_TRACE_FILE");

  if (path == NULL)
    {
      return;
    }
  va_start (ap, fmt);
  vsnprintf (body, sizeof (body), fmt, ap);
  va_end (ap);
  std::lock_guard<std::mutex> hold (tla_Mutex);
  if (fp == NULL)
    {
      fp = fopen (path, "a");
    }
  if (fp != NULL)
    {
      fprintf (fp, "%s seq=%llu p=%c %s\n", strncmp (body, "probe ", 6) == 0 ? "TLAPROBE" : "TLATRACE", ++seq, tla_Who,
	       body);
      fflush (fp);
    }
}

static void
tla_interrupt_later (int tran_index, int ms)
{
  std::thread ([tran_index, ms] ()
  {
    /* as csql_hangup_watch::interrupt (): a foreign thread needs an entry and its error context */
    cubthread::entry *entry_p;

    usleep (ms * 1000);
    entry_p = cubthread::get_manager ()->claim_entry ();
    if (entry_p == NULL)
      {
	return;
      }
    entry_p->register_id ();
    entry_p->type = TT_SERVER;
    entry_p->tran_index = -1;
    entry_p->m_status = cubthread::entry::status::TS_RUN;
    entry_p->shutdown = false;
    entry_p->get_error_context ().register_thread_local ();
    (void) logtb_set_tran_index_interrupt (NULL, tran_index, true);
    entry_p->tran_index = NULL_TRAN_INDEX;
    entry_p->m_status = cubthread::entry::status::TS_DEAD;
    entry_p->private_lru_index = -1;
    entry_p->m_is_private_lru_enabled = false;
    entry_p->get_error_context ().deregister_thread_local ();
    entry_p->unregister_id ();
    cubthread::get_manager ()->retire_entry (*entry_p);
  }).detach ();
}

static void
tla_probe (const char *path)
{
  FILE *list = fopen (path, "r");
  char line[PATH_MAX + 32], name[PATH_MAX], answer[8];
  int op, arg1, got;

  while (list != NULL && fgets (line, sizeof (line), list) != NULL)
    {
      if (sscanf (line, "%d %d %s", &op, &arg1, name) == 3)
	{
	  int result = csql_tool_file_op (op, 0, arg1, 0644, 0, name, (int) strlen (name) + 1, answer, sizeof (answer), &got);

	  tla_trace ("probe op=%d arg=%d path=%s result=%d", op, arg1, name, result);
	}
    }
  if (list != NULL)
    {
      fclose (list);
    }
}
''')
# the wait: which way it ended
after('''      if (n > 0)
	{
	  return true;
	}
      if ((n < 0 && errno != EINTR) || logtb_is_interrupted_tran (thread_p, false, &continue_checking, w->tran_index))
	{
''', '''	  tla_Intr = n >= 0 || errno == EINTR;
''')
before('''  THREAD_ENTRY *thread_p = thread_get_thread_entry_info ();
  bool continue_checking = true;

  for (;;)
    {
      struct pollfd pfd = { w->fd, events, 0 };
''', '''  tla_Intr = false;
''')
# the send
after('''  if (w->gave_up)
    {
''', '''      tla_trace ("a=Head out=fail");
''')
before('''  for (int i = 0; i < parts; i++)
    {
      for (size_t done = 0; done < part[i].iov_len;)
''', '''  tla_trace ("a=Head out=mid");
  tla_Intr = false;
''')
after('''	      w->gave_up = w->torn = true;
''', '''	      tla_trace (tla_Intr ? "a=AbandonSend" : "a=Body out=fail");
''')
before('''  return true;
}

static bool
csql_wire_recv (csql_tool_wire *w, char *buf, size_t size)
''', '''  tla_trace ("a=Body out=sent");
''')
# the answer
after('''      else if (n == 0 || errno != EINTR)
	{
	  w->gave_up = true;
''', '''	  tla_trace (tla_Intr ? "a=Abandon" : "a=Eof");
''')
before('''      ssize_t n = csql_wire_wait (w, POLLIN) ? recv (w->fd, buf + done, size - done, 0) : 0;
''', '''      tla_Intr = false;
''')
after('''  csql_Wire = (csql_tool_wire *) wire;
''', '''  tla_Who = wire != NULL ? 'W' : 'S';
''')
before('''  std::lock_guard<std::recursive_mutex> hold (w->mutex);
''', '''  /* CUBRID_TLA_W_DELAY_MS: a frame of a thread the session's thread started waits before it begins */
  if (tla_Who == 'W' && getenv ("CUBRID_TLA_W_DELAY_MS") != NULL)
    {
      static std::atomic<bool> armed (false);

      if (getenv ("CUBRID_TLA_INTR_MS") != NULL && !armed.exchange (true))
	{
	  tla_interrupt_later (w->tran_index, atoi (getenv ("CUBRID_TLA_INTR_MS")));
	}
      usleep (atoi (getenv ("CUBRID_TLA_W_DELAY_MS")) * 1000);
    }
  if (tla_Who == 'S' && getenv ("CUBRID_TLA_PROBE_FILE") != NULL)
    {
      static std::atomic<bool> probed (false);

      if (!probed.exchange (true))
	{
	  tla_probe (getenv ("CUBRID_TLA_PROBE_FILE"));
	}
    }
''')
after('''  std::lock_guard<std::recursive_mutex> hold (w->mutex);
''', '''  tla_trace ("a=Begin k=%s", tla_Who == 'W' ? "wr" : "op");
''')
before('''  *answer_got = size;
  return ntohl (status);
''', '''  tla_trace ("a=Wait res=%s", (int) ntohl (status) < 0 ? "err" : "ok");
''')
after('''      const struct iovec part = { &frame[0], frame.size () };
      std::lock_guard<std::recursive_mutex> hold (csql_Wire->mutex);

''', '''      tla_trace ("a=Begin k=out");
''')
after('''      if (csql_Wire->gave_up && !csql_Wire->torn)
	{
''', '''	  tla_trace ("a=Head out=fail");
''')
after('''	      /* the utility joined its threads: the connection is this thread's alone again */
''', '''	      if (csql_Wire != nullptr)
		{
		  tla_trace ("a=SEndR closed=%d", wire.gave_up);
		}
''')
open(P, 'w').write(s)
