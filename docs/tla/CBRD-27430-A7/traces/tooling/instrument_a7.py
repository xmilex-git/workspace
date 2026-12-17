#!/usr/bin/env python3
# instrument_a7.py <worktree>: TLATRACE events for docs/tla/CBRD-27430-A7 (adds lines only)
import sys
W = sys.argv[1] + '/src/'
def edit(path, anchor, add, where='after', n=1):
    s = open(W + path).read()
    assert s.count(anchor) == n, (path, s.count(anchor), anchor[:80])
    s = s.replace(anchor, anchor + add if where == 'after' else add + anchor)
    open(W + path, 'w').write(s)

DECL = '''extern void tla7_trace (const char *action, const char *extra);
'''
# the tracer, in the folded dispatch's file
edit('method/query_method.cpp', '''/* client/server boundary flag (network_interface_sr.cpp) */
extern thread_local unsigned int db_on_server;
''', r'''
/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-A7, events of the sessions into $CUBRID_TLA_TRACE_FILE; p is
 * the session's number in the order its first event came */
#include <map>
#include <mutex>
void
tla7_trace (const char *action, const char *extra)
{
  static std::mutex mtx;
  static unsigned long long seq = 0;
  static std::map<const void *, int> sessions;
  static FILE *fp = NULL;
  const char *path = getenv ("CUBRID_TLA_TRACE_FILE");

  if (path == NULL || !csc_bracket_is_active ())
    {
      return;
    }
  std::lock_guard<std::mutex> lock (mtx);
  const void *key = csc_current ();
  auto it = sessions.find (key);
  int p;
  if (it != sessions.end ())
    {
      p = it->second;
    }
  else
    {
      p = (int) sessions.size () + 1;
      sessions[key] = p;
    }
  if (fp == NULL)
    {
      fp = fopen (path, "a");
    }
  if (fp != NULL)
    {
      fprintf (fp, "TLATRACE seq=%llu a=%s p=%d%s%s\n", ++seq, action, p, extra[0] ? " " : "", extra);
      fflush (fp);
    }
}
''')
# Call: after the depth check; deep=1 when refused
edit('method/query_method.cpp', '''  if (UNIT_TEST_CHOICE ("dispatch.too_deep", NULL, depth > METHOD_MAX_RECURSION_DEPTH))
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_SP_TOO_MANY_NESTED_CALL, 0);
      error = ER_SP_TOO_MANY_NESTED_CALL;
    }
''', '''  tla7_trace ("Call", error == ER_SP_TOO_MANY_NESTED_CALL ? "deep=1" : "deep=0");
  bool tla7_drained = false;
''')
edit('method/query_method.cpp', '''	  h->free_deferred_query_handler ();
''', '''	  tla7_drained = true;
''')
edit('method/query_method.cpp', '''  db_on_server = save_on_server;
  return error;
}
''', '''  tla7_trace ("Exit", tla7_drained ? "drain=1" : "drain=0");
''', where='before')
# Query1 / Query2: a query nested in a dispatch starts and ends
edit('query/query_manager.c', '''extern bool csc_in_method_dispatch (void);	/* client_session_context.cpp */
''', DECL)
edit('query/query_manager.c', '''  /* execute the query with the value list, if any */
  query_p->list_id = qexec_execute_query (thread_p, xasl_p, dbval_count, dbvals_p, query_p->query_id);
''', '''#if defined (SERVER_MODE)
  if (IS_IN_METHOD_OR_JSP_CALL ())
    {
      tla7_trace ("Query1", "");
    }
#endif
''', where='before')
edit('query/query_manager.c', '''  if (IS_IN_METHOD_OR_JSP_CALL ())
    {
      UNIT_TEST_STEP ("query.out");
    }
''', '''#if defined (SERVER_MODE)
  if (IS_IN_METHOD_OR_JSP_CALL ())
    {
      tla7_trace ("Query2", "");
    }
#endif
''')
# Commit: a transaction end inside a dispatch reaches pgbuf_unfix_all
edit('storage/page_buffer.c', '''extern bool csc_in_method_dispatch (void);	/* client_session_context.cpp */
''', DECL)
edit('storage/page_buffer.c', '''  if (csc_in_method_dispatch ())
    {
      return;
''', '''  if (csc_in_method_dispatch ())
    {
      tla7_trace ("Commit", "");
    }
''', where='before')
