# TLATRACE instrumentation for docs/tla/CBRD-27430-B1b at #672 (the server's seats; scratch worktree only; adds lines
# only). usage: python3 instrument_b1b.py <worktree>
# Broker and server append "TLATRACE <ns> <pid> <Action> k=v ..." to $CUBRID_TLATRACE_OUT; events_b1b.py merges them.
import re, sys
W = sys.argv[1]
HERE = sys.argv[0].rsplit("/", 1)[0]
HDR = re.search(r"HDR = r\'\'\'(.*?)\'\'\'", open(HERE + "/../b1a/instrument.py").read(), re.S).group(1)
open(f"{W}/src/base/tla_trace.h", "w").write(HDR)


def edit(path, pairs):
    p = f"{W}/{path}"
    s = open(p).read()
    for o, n in pairs:
        assert s.count(o) == 1, (path, s.count(o), o[:100])
        it = iter(n.split("\n"))
        assert all(any(l == m for m in it) for l in o.split("\n")), (path, o[:60])	# adds lines only
        s = s.replace(o, n)
    open(p, "w").write(s)


# ---------------------------------------------------------------- broker: a dispatch (a new job, or one put back)
edit("src/broker/broker_direct.cpp", [
  ('#include <algorithm>\n', '#include <algorithm>\n#include "tla_trace.h"\n'),
  ('''  UNIT_TEST_STEP ("brd.disp.start");
''', '''  UNIT_TEST_STEP ("brd.disp.start");
  if (m->shm->keep_connection == KEEP_CON_AUTO)	/* the AUTO broker's (the seat holders' broker is ON) */
    {
      tla_trace ("Disp id=%d waiting=%d last=%d", job->id, pj->waiting ? 1 : 0, pj->last ? 1 : 0);
    }
'''),
])

# ---------------------------------------------------------------- server: adoption
edit("src/connection/adoption.cpp", [
  ('#include "adoption.hpp"\n', '#include "adoption.hpp"\n#include "tla_trace.h"\n'),
  ('''    static thread_local std::shared_ptr<session_binding> current_binding;
''', '''    static thread_local std::shared_ptr<session_binding> current_binding;
    static thread_local unsigned tla_tok = 0;
    unsigned tla_tok_get (void)
    {
      return tla_tok;
    }
'''),
  ('''	  current_binding->wake_fd = wake_fd;
	  return true;
''', '''	  current_binding->wake_fd = wake_fd;
	  tla_tok = token;
	  return true;
'''),
  ('''      UNIT_TEST_STEP ("adopt.auto.idle");
''', '''      UNIT_TEST_STEP ("adopt.auto.idle");
      tla_trace ("Top tok=%u clean=1", tla_tok);
'''),
  ('''	  UNIT_TEST_STEP ("adopt.auto.reset_yielded");
''', '''	  UNIT_TEST_STEP ("adopt.auto.reset_yielded");
	  tla_trace ("Rst tok=%u rreq=1", tla_tok);
'''),
  ('''      UNIT_TEST_STEP ("adopt.auto.no_reset");
''', '''      UNIT_TEST_STEP ("adopt.auto.no_reset");
      tla_trace ("Rst tok=%u rreq=0", tla_tok);
'''),
  ('''	  UNIT_TEST_STEP ("adopt.auto.seat_yielded");
''', '''	  UNIT_TEST_STEP ("adopt.auto.seat_yielded");
	  tla_trace ("Wch tok=%u go=1", tla_tok);
'''),
  ('''      UNIT_TEST_STEP ("adopt.auto.seat_unwanted");
''', '''      UNIT_TEST_STEP ("adopt.auto.seat_unwanted");
      tla_trace ("Wch tok=%u go=0", tla_tok);
'''),
  ('''      const bool yielded = current_binding->state.exchange (execution_state::closing) == execution_state::yielded;
''', '''      const bool yielded = current_binding->state.exchange (execution_state::closing) == execution_state::yielded;
      tla_trace ("Finish tok=%u yld=%d", tla_tok, yielded ? 1 : 0);
'''),
  ('''	std::lock_guard<std::mutex> guard (m.registry_mutex);
	for (const auto &pair : m.registry)
	  {
	    execution_state expected = execution_state::idle;
	    if (pair.second.binding->state.compare_exchange_strong (expected, execution_state::yielded))
	      {
		binding = pair.second.binding;
		break;
	      }
	  }
      }
      UNIT_TEST_STEP ("adopt.yield.cas");
      if (binding == nullptr)
	{
	  return false;
	}
      wake_session (binding);
''', '''	std::lock_guard<std::mutex> guard (m.registry_mutex);
	tla_trace ("CStart op=try");
	for (const auto &pair : m.registry)
	  {
	    execution_state expected = execution_state::idle;
	    const bool tla_auto = std::strncmp (pair.second.broker_name, "b1b", BROKER_NAME_MAX) == 0;
	    if (tla_auto)
	      {
		tla_trace ("TCasTry tok=%u", pair.first);
	      }
	    if (pair.second.binding->state.compare_exchange_strong (expected, execution_state::yielded))
	      {
		tla_trace ("TCasOk tok=%u", pair.first);
		binding = pair.second.binding;
		break;
	      }
	  }
	tla_trace ("TEnd rep=%d", binding != nullptr ? 1 : 0);
      }
      UNIT_TEST_STEP ("adopt.yield.cas");
      if (binding == nullptr)
	{
	  return false;
	}
      wake_session (binding);
      tla_trace ("TWake");
'''),
  ('''	if (exceeded)
	  {
	    m.seats_wanted.store (true);
	    reject.seat_generation = m.seat_generation;
	  }
''', '''	if (exceeded)
	  {
	    m.seats_wanted.store (true);
	    reject.seat_generation = m.seat_generation;
	  }
	if (body.keep_con_auto)
	  {
	    tla_trace (exceeded ? "HRefuse" : "HOk");
	  }
'''),
  ('''      std::lock_guard<std::mutex> guard (m.registry_mutex);
      for (const auto &pair : m.registry)
	{
	  const std::shared_ptr<session_binding> &binding = pair.second.binding;
''', '''      std::lock_guard<std::mutex> guard (m.registry_mutex);
      tla_trace ("CStart op=reset");
      for (const auto &pair : m.registry)
	{
	  const std::shared_ptr<session_binding> &binding = pair.second.binding;
'''),
  ('''	  binding->reset_requested.store (true);
	  execution_state expected = execution_state::idle;
	  if (binding->state.compare_exchange_strong (expected, execution_state::yielded))
	    {
	      wake_session (binding);	/* registry -> binding is the lock order of registry_set_tran_index */
	    }
''', '''	  binding->reset_requested.store (true);
	  tla_trace ("RMark tok=%u", pair.first);
	  execution_state expected = execution_state::idle;
	  if (binding->state.compare_exchange_strong (expected, execution_state::yielded))
	    {
	      wake_session (binding);	/* registry -> binding is the lock order of registry_set_tran_index */
	    }
	  tla_trace ("RCas tok=%u", pair.first);
'''),
  ('''	    m->registry.erase (it);
	    found = true;
''', '''	    m->registry.erase (it);
	    found = true;
	    if (token == tla_tok)
	      {
		tla_trace ("Send tok=%u", token);	/* an AUTO session's (tla_tok: registry_auto_enable) */
	      }
'''),
])

# ---------------------------------------------------------------- server: the CAS read path
edit("src/broker/cas_conn_helpers.c", [
  ('#include "adoption.hpp"\n', '''#include "adoption.hpp"
#include "tla_trace.h"
namespace cubconn { namespace adoption { unsigned tla_tok_get (void); } }
'''),
  ('''  if (!cubconn::adoption::registry_auto_begin_request ())
    {
      as_info->con_status = CON_STATUS_CLOSE_AND_CONNECT;
    }
''', '''  if (!cubconn::adoption::registry_auto_begin_request ())
    {
      as_info->con_status = CON_STATUS_CLOSE_AND_CONNECT;
    }
  tla_trace ("Rd tok=%u ret=%d ok=%d", cubconn::adoption::tla_tok_get (), ret_value,
	     as_info->con_status == CON_STATUS_CLOSE_AND_CONNECT ? 0 : 1);
'''),
])
edit("src/broker/cas_network.c", [
  ('#include "adoption.hpp"\n', '''#include "adoption.hpp"
#include "tla_trace.h"
namespace cubconn { namespace adoption { unsigned tla_tok_get (void); } }
'''),
  ('''	  if (!cubconn::adoption::registry_auto_is_yielded ())
	    {
	      goto retry_poll;
	    }
''', '''	  if (!cubconn::adoption::registry_auto_is_yielded ())
	    {
	      goto retry_poll;
	    }
	  tla_trace ("WakeSeen tok=%u", cubconn::adoption::tla_tok_get ());
'''),
])

# ---------------------------------------------------------------- server: the session thread
edit("src/connection/driver_session.cpp", [
  ('''        "bridge_lease_next", "cas_Log_own", "stream_Log",
''', '''        "bridge_lease_next", "cas_Log_own", "stream_Log",
        "cubconn::adoption::tla_tok",	/* the instrumentation's own: the token of the thread's last AUTO session */
'''),
  ('#include "driver_session.hpp"\n', '#include "driver_session.hpp"\n#include "tla_trace.h"\n'),
  ('''	      /* nothing of this connection outlives a detach here: the session may be yielded while it waits */
	      registry_auto_ready ();
	    }
	  fn_ret = cas_process_request (fd, &net_buf, &req_info, wake_fd);
''', '''	      /* nothing of this connection outlives a detach here: the session may be yielded while it waits */
	      registry_auto_ready ();
	    }
	  else if (wake_fd >= 0)
	    {
	      tla_trace ("Top tok=%u clean=0", tla_tok_get ());
	    }
	  fn_ret = cas_process_request (fd, &net_buf, &req_info, wake_fd);
	  if (wake_fd >= 0)
	    {
	      tla_trace ("Ret tok=%u keep=%d", tla_tok_get (), fn_ret == FN_KEEP_CONN ? 1 : 0);
	    }
'''),
  ('''    static void
    request_loop (int fd, int client_version''', '''    unsigned tla_tok_get (void);
    static void
    request_loop (int fd, int client_version'''),
  ('''						&kept);
''', '''						&kept);
	      tla_trace ("Claim tok=%u sid=%u res=%s", params.token, (unsigned) session_id,
			 err == NO_ERROR ? "ok" : err == ER_SES_SESSION_EXPIRED ? "expired"
			 : err == ER_SES_SESSION_SECRET_MISMATCH ? "secret" : "busy");
'''),
  ('''		  csc_activate (ctx);
		  UNIT_TEST_STEP ("drv.sess.swapped");
''', '''		  csc_activate (ctx);
		  UNIT_TEST_STEP ("drv.sess.swapped");
		  tla_trace ("Swap tok=%u", params.token);
'''),
  ('''	  err = boot_resume_client (&credential, info.db_passwd);
''', '''	  err = boot_resume_client (&credential, info.db_passwd);
	  tla_trace ("Auth tok=%u ok=%d", params.token, err == NO_ERROR ? 1 : 0);
'''),
  ('''	  err = db_restart_ex (program_name, info.db_name, info.db_user, info.db_passwd, NULL, params.client_type);
''', '''	  err = db_restart_ex (program_name, info.db_name, info.db_user, info.db_passwd, NULL, params.client_type);
	  if (params.keep_con_auto)
	    {
	      tla_trace ("Create tok=%u ok=%d sid=%u", params.token, err == NO_ERROR ? 1 : 0,
			 (unsigned) db_get_session_id ());
	    }
'''),
  ('''	  db_set_keep_session (yielded || login_refused);
	  (void) ux_end_session ();
''', '''	  db_set_keep_session (yielded || login_refused);
	  (void) ux_end_session ();
	  if (params.keep_con_auto) tla_trace ("End tok=%u", params.token);
'''),
  ('''	  session_rekeep_client_context (entry_p);
''', '''	  session_rekeep_client_context (entry_p);
	  if (params.keep_con_auto) tla_trace ("End tok=%u", params.token);
'''),
  ('''	  css_free_conn (conn);	/* gives the seat back by conn->fold_seat */
''', '''	  css_free_conn (conn);	/* gives the seat back by conn->fold_seat */
	  if (params.keep_con_auto) tla_trace ("Free tok=%u", params.token);
'''),
  ('''      csc_deactivate ();
      UNIT_TEST_STEP ("drv.sess.deact");
''', '''      csc_deactivate ();
      UNIT_TEST_STEP ("drv.sess.deact");
      if (params.keep_con_auto) tla_trace ("Deact tok=%u", params.token);
'''),
])

# ---------------------------------------------------------------- server: the session control daemon
edit("src/session/session.c", [
  ('#include "boot_sr.h"\n', '#include "boot_sr.h"\n#include "tla_trace.h"\n'),
  ('''	  if (is_expired)
	    {
	      /* Destroy this session after the iteration.''', '''	  if (is_expired)
	    {
	      tla_trace ("XScan sid=%u", (unsigned) state->id);
	      /* Destroy this session after the iteration.'''),
  ('''	      /* ended in the meantime */
''', '''	      /* ended in the meantime */
	      tla_trace ("XRecheck sid=%u exp=0", (unsigned) expired_sid_buffer[sid_index]);
'''),
  ('''	  if (!is_expired)
	    {
	      pthread_mutex_unlock (&state->mutex);
	      continue;
	    }
''', '''	  tla_trace ("XRecheck sid=%u exp=%d", (unsigned) expired_sid_buffer[sid_index], is_expired ? 1 : 0);
	  if (!is_expired)
	    {
	      pthread_mutex_unlock (&state->mutex);
	      continue;
	    }
'''),
  ('''	  (void) session_state_uninit (state);

	  if (!sessions.states_hashmap.erase_locked (thread_p, expired_sid_buffer[sid_index], state))
''', '''	  (void) session_state_uninit (state);
	  tla_trace ("XTear sid=%u", (unsigned) expired_sid_buffer[sid_index]);

	  if (!sessions.states_hashmap.erase_locked (thread_p, expired_sid_buffer[sid_index], state))
'''),
  ('''exit_on_end:
  if (active_sessions.session_ids != NULL)
    {
      assert (active_sessions.count > 0);
''', '''exit_on_end:
  tla_trace ("XEnd");
  if (active_sessions.session_ids != NULL)
    {
      assert (active_sessions.count > 0);
'''),
])
print("instrumented", W)
