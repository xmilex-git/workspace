# TLATRACE instrumentation for docs/tla/CBRD-27430-I12 (HaNotice), scratch worktree only; adds lines only.
# usage: python3 instrument.py <worktree at fold-680's engine commit>
# The broker and the server append "TLATRACE <ns> <pid> <Event> k=v ..." to $CUBRID_TLATRACE_OUT; <ns> is
# CLOCK_MONOTONIC, taken before a send for the events whose message the peer reads. events.py turns the merged log
# into the model's events.
# Stimulus (not the code under test): with CUBRID_TLA_B3_HB set, `cubrid changemode` skips its ha_mode check and the
# server runs the requested change as the heartbeat would (css_change_ha_server_state, heartbeat=true), as m650's.
import re, sys
W = sys.argv[1]
HERE = sys.argv[0].rsplit("/", 1)[0]
HDR = re.search(r"HDR = r'''(.*?)'''", open(HERE + "/../b1a/instrument.py").read(), re.S).group(1)
HDR = HDR.replace('#include <unistd.h>\n', '#include <unistd.h>\n#include <sys/syscall.h>\n#include <string.h>\n')
open(f"{W}/src/base/tla_trace.h", "w").write(HDR)


def edit(path, pairs):
    p = f"{W}/{path}"
    s = open(p).read()
    for o, n in pairs:
        assert s.count(o) == 1, (path, s.count(o), o[:100])
        s = s.replace(o, n)
    open(p, "w").write(s)


WR = '  tla_trace ("Write mask=%u", cubconn::adoption::tla_refused_types ());\n'
edit("src/connection/server_support.c", [
  ('#include "server_support.h"\n', '#include "server_support.h"\n#include "tla_trace.h"\n'),
  ('      ha_Repl_delay_detected = true;\n', '      ha_Repl_delay_detected = true;\n    ' + WR),
  ('      ha_Repl_delay_detected = false;\n', '      ha_Repl_delay_detected = false;\n    ' + WR),
  ('	  ha_Server_state = new_state;\n', '	  ha_Server_state = new_state;\n	' + WR),
  ('	  ha_Server_state = state;\n', '	  ha_Server_state = state;\n	' + WR),
])
edit("src/communication/network_interface_cl.c", [
  ('''      if (css_change_ha_server_state (thread_p, state, force, timeout, false) != NO_ERROR)
''', '''      if (getenv ("CUBRID_TLA_B3_HB") != NULL)
	{
	  (void) css_change_ha_server_state (thread_p, state, force, timeout, true);
	}
      if (css_change_ha_server_state (thread_p, state, force, timeout, false) != NO_ERROR)
'''),
])
edit("src/executables/util_cs.c", [
  ('''  if (HA_DISABLED ())
    {
      PRINT_AND_LOG_ERR_MSG (msgcat_message (MSGCAT_CATALOG_UTILS, MSGCAT_UTIL_SET_CHANGEMODE,
					     CHANGEMODE_MSG_NOT_HA_MODE));
''', '''  if (getenv ("CUBRID_TLA_B3_HB") == NULL)
  if (HA_DISABLED ())
    {
      PRINT_AND_LOG_ERR_MSG (msgcat_message (MSGCAT_CATALOG_UTILS, MSGCAT_UTIL_SET_CHANGEMODE,
					     CHANGEMODE_MSG_NOT_HA_MODE));
'''),
])
edit("src/connection/adoption.hpp", [
  ('''    void admission_changed (void);
''', '''    void admission_changed (void);
    std::uint32_t tla_refused_types (void);
'''),
])
edit("src/connection/adoption.cpp", [
  ('#include "adoption.hpp"\n', '#include "adoption.hpp"\n#include "tla_trace.h"\n'),
  # which broker process a channel is (not a model step: events.py reads it to tell channels apart)
  ("""		    std::uint64_t &latest = m->latest_channel[ch->broker_name];
		    latest = std::max (latest, ch->id);
""", """		    std::uint64_t &latest = m->latest_channel[ch->broker_name];
		    latest = std::max (latest, ch->id);
		    struct ucred tla_cred;
		    socklen_t tla_len = sizeof (tla_cred);
		    if (getsockopt (ch->fd, SOL_SOCKET, SO_PEERCRED, &tla_cred, &tla_len) != 0)
		      {
			tla_cred.pid = -1;
		      }
		    tla_trace ("Hello ch=%llu broker=%s peer=%d", (unsigned long long) ch->id, ch->broker_name,
			       (int) tla_cred.pid);
"""),
  ('''    void
    admission_changed (void)
    {
''', '''    std::uint32_t
    tla_refused_types (void)
    {
      return admission_refused_types ();
    }

    void
    admission_changed (void)
    {
'''),
  # Push: the send's time before the sends; the event after the hold's walks (one model step)
  ('''	admission_body body;
	body.refused_types = admission_refused_types ();
	UNIT_TEST_STEP ("adopt.admission.read");
''', '''	admission_body body;
	body.refused_types = admission_refused_types ();
	UNIT_TEST_STEP ("adopt.admission.read");
	const long long tla_ns = tla_now ();
'''),
  ('''	for (const std::string &name : names)
	  {
	    if (!broker_has_live_channel (*m, name))
	      {
		ha_close_set (*m, name, body.refused_types);
	      }
	  }
''', '''	for (const std::string &name : names)
	  {
	    if (!broker_has_live_channel (*m, name))
	      {
		ha_close_set (*m, name, body.refused_types);
	      }
	  }
	tla_trace_at (tla_ns, "Push mask=%u", body.refused_types);
'''),
  # RecvAck and ChanDown: the time before ha_close_set, whose walk wakes the sessions (their Close comes after)
  ('''		  UNIT_TEST_STEP ("adopt.ack.recv");
		  ha_close_set (*m, ch->broker_name, body.refused_types);
''', '''		  UNIT_TEST_STEP ("adopt.ack.recv");
		  const long long tla_ns = tla_now ();
		  ha_close_set (*m, ch->broker_name, body.refused_types);
		  tla_trace_at (tla_ns, "RecvAck mask=%u", body.refused_types);
'''),
  ('''	  std::lock_guard<std::mutex> guard (m->admission_mutex);
	  if (!broker_has_live_channel (*m, ch->broker_name))
	    {
	      ha_close_set (*m, ch->broker_name, admission_refused_types ());
	    }
''', '''	  std::lock_guard<std::mutex> guard (m->admission_mutex);
	  const long long tla_ns = tla_now ();
	  if (!broker_has_live_channel (*m, ch->broker_name))
	    {
	      ha_close_set (*m, ch->broker_name, admission_refused_types ());
	    }
	  tla_trace_at (tla_ns, "ChanDown mask=%u ch=%llu broker=%s", admission_refused_types (), (unsigned long long) ch->id,
		     ch->broker_name);
'''),
  ('''      current_binding->state.store (execution_state::idle);
      UNIT_TEST_STEP ("adopt.auto.idle");
''', '''      current_binding->state.store (execution_state::idle);
      tla_trace ("EndReq port=%d", (int) current_binding->client_port);
      UNIT_TEST_STEP ("adopt.auto.idle");
'''),
  ('''	  (void) current_binding->state.compare_exchange_strong (expected, execution_state::yielded);
	  wake_session (current_binding);
	  UNIT_TEST_STEP ("adopt.auto.ha_yielded");
''', '''	  (void) current_binding->state.compare_exchange_strong (expected, execution_state::yielded);
	  tla_trace ("IdleCheck port=%d refused=1", (int) current_binding->client_port);
	  wake_session (current_binding);
	  UNIT_TEST_STEP ("adopt.auto.ha_yielded");
'''),
  ('''      if (!current_binding->keep_auto)
	{
	  return;		/* an ON session yields no seat */
	}
''', '''      tla_trace ("IdleCheck port=%d refused=0", (int) current_binding->client_port);
      if (!current_binding->keep_auto)
	{
	  return;		/* an ON session yields no seat */
	}
'''),
  ('''      const bool taken = current_binding->state.compare_exchange_strong (expected, execution_state::busy)
			 || expected == execution_state::busy;
''', '''      const bool taken = current_binding->state.compare_exchange_strong (expected, execution_state::busy)
			 || expected == execution_state::busy;
      if (expected != execution_state::busy)
	{
	  tla_trace ("BeginReq port=%d ok=%d", (int) current_binding->client_port, taken ? 1 : 0);
	}
'''),
  ('''      const bool yielded = current_binding->state.exchange (execution_state::closing) == execution_state::yielded;
''', '''      const bool yielded = current_binding->state.exchange (execution_state::closing) == execution_state::yielded;
      tla_trace ("Close port=%d yielded=%d", (int) current_binding->client_port, yielded ? 1 : 0);
'''),
])
edit("src/connection/driver_session.cpp", [
  ('#include "driver_session.hpp"\n', '#include "driver_session.hpp"\n#include "tla_trace.h"\n'),
  ('''      UNIT_TEST_STEP ("drv.sess.admitted");
''', '''      UNIT_TEST_STEP ("drv.sess.admitted");
      tla_trace ("Admit port=%d ok=1", (int) params.client_port);
'''),
  ('''	    send_error_reply (params.client_fd, CAS_INFO_STATUS_INACTIVE, CAS_ERROR_INDICATOR, CAS_ER_FREE_SERVER,
			      deny);
''', '''	    tla_trace ("Admit port=%d ok=0", (int) params.client_port);
	    send_error_reply (params.client_fd, CAS_INFO_STATUS_INACTIVE, CAS_ERROR_INDICATOR, CAS_ER_FREE_SERVER,
			      deny);
'''),
])
edit("src/broker/broker_direct.cpp", [
  ('#include "broker_direct.h"\n', '#include "broker_direct.h"\n#include "tla_trace.h"\n'),
  ('''		ch->refused_types.store (ab.refused_types);
		UNIT_TEST_STEP ("brd.reader.stored");
''', '''		ch->refused_types.store (ab.refused_types);
		tla_trace ("Take mask=%u", ab.refused_types);
		UNIT_TEST_STEP ("brd.reader.stored");
'''),
  ('''		(void) channel_send (*ch, adopt::msg_op::ADMISSION_ACK, &ab, sizeof (ab));
''', '''		tla_trace ("Ack mask=%u", ab.refused_types);
		(void) channel_send (*ch, adopt::msg_op::ADMISSION_ACK, &ab, sizeof (ab));
'''),
  ('''  if (no_server_admits (*m))
    {
''', '''  if (no_server_admits (*m))
    {
      tla_trace ("Park port=%d acked=0", (int) job->port);
'''),
  ('''  /* The db_info of an SSL client is encrypted; its server ends TLS and reads the packet.  No ack here: the driver
''', '''  tla_trace ("Park port=%d acked=1", (int) job->port);
  /* The db_info of an SSL client is encrypted; its server ends TLS and reads the packet.  No ack here: the driver
'''),
])
print("instrumented", W)
