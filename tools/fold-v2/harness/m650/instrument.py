# TLATRACE instrumentation for docs/tla/CBRD-27430-admission (scratch worktree only; adds lines only).
# usage: python3 instrument.py <worktree>
# The broker and the server append "TLATRACE <ns> <pid> <Action> k=v ..." to $CUBRID_TLATRACE_OUT; <ns> is
# CLOCK_MONOTONIC, taken before a send for the events whose message the peer reads. events.py turns the merged
# log into the model's events.
# Stimulus (not the code under test): with CUBRID_TLA_B3_HB set, `cubrid changemode` skips its ha_mode check and
# the server runs the requested change as the heartbeat would (css_change_ha_server_state, heartbeat=true).
# CUBRID_TLA_M650_SEND_DELAY_MS holds a changer between its read and its send (the admission mutex held).
import re, sys
W = sys.argv[1]
HERE = sys.argv[0].rsplit("/", 1)[0]
HDR = re.search(r"HDR = r'''(.*?)'''", open(HERE + "/../b1a/instrument.py").read(), re.S).group(1)
HDR = HDR.replace('#include <unistd.h>\n', '#include <unistd.h>\n#include <sys/syscall.h>\n#include <string.h>\n')
HDR = HDR.replace('#define tla_trace(...) tla_trace_at (tla_now (), __VA_ARGS__)',
                  '#define tla_trace(...) tla_trace_at (tla_now (), __VA_ARGS__)\n'
                  '#define TLA_TID ((int) syscall (SYS_gettid))')
open(f"{W}/src/base/tla_trace.h", "w").write(HDR)


def edit(path, pairs):
    p = f"{W}/{path}"
    s = open(p).read()
    for o, n in pairs:
        assert s.count(o) == 1, (path, s.count(o), o[:100])
        s = s.replace(o, n)
    open(p, "w").write(s)


WR = '  tla_trace ("Write tid=%d mask=%u", TLA_TID, cubconn::adoption::tla_refused_types ());\n'
edit("src/connection/server_support.c", [
  ('#include "server_support.h"\n', '#include "server_support.h"\n#include "tla_trace.h"\n'),
  ('      ha_Repl_delay_detected = true;\n', '      ha_Repl_delay_detected = true;\n    ' + WR),
  ('      ha_Repl_delay_detected = false;\n', '      ha_Repl_delay_detected = false;\n    ' + WR),
  ('	  ha_Server_state = new_state;\n', '	  ha_Server_state = new_state;\n	' + WR),
  ('	  ha_Server_state = state;\n', '	  ha_Server_state = state;\n	' + WR),
])
edit("src/communication/network_interface_sr.cpp", [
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
  ('''	admission_body body;
	body.refused_types = admission_refused_types ();
	for (const auto &ch : brokers)
	  {
	    (void) send_message (*ch, msg_op::ADMISSION, &body, sizeof (body));
	  }
''', '''	admission_body body;
	body.refused_types = admission_refused_types ();
	tla_trace ("LockRead db=%s tid=%d mask=%u listed=%d", m->db_name.c_str (), TLA_TID, body.refused_types,
		   (int) brokers.size ());
	if (getenv ("CUBRID_TLA_M650_SEND_DELAY_MS") != NULL)
	  {
	    usleep (1000 * atoi (getenv ("CUBRID_TLA_M650_SEND_DELAY_MS")));
	  }
	const long long tla_ns = tla_now ();
	for (const auto &ch : brokers)
	  {
	    (void) send_message (*ch, msg_op::ADMISSION, &body, sizeof (body));
	  }
	tla_trace_at (tla_ns, "Send db=%s tid=%d", m->db_name.c_str (), TLA_TID);
'''),
  ('''		  ch->hello_done.store (true);
		  std::lock_guard<std::mutex> guard (m->admission_mutex);
		  admission_body admission;
		  admission.refused_types = admission_refused_types ();
		  (void) send_message (*ch, msg_op::ADMISSION, &admission, sizeof (admission));
''', '''		  ch->hello_done.store (true);
		  tla_trace ("HelloAck db=%s ch=%llu", m->db_name.c_str (), (unsigned long long) ch->id);
		  std::lock_guard<std::mutex> guard (m->admission_mutex);
		  admission_body admission;
		  admission.refused_types = admission_refused_types ();
		  tla_trace ("HLockRead db=%s ch=%llu mask=%u", m->db_name.c_str (), (unsigned long long) ch->id,
			     admission.refused_types);
		  const long long tla_ns = tla_now ();
		  (void) send_message (*ch, msg_op::ADMISSION, &admission, sizeof (admission));
		  tla_trace_at (tla_ns, "HSend db=%s ch=%llu", m->db_name.c_str (), (unsigned long long) ch->id);
'''),
  ('''channel_done:
''', '''channel_done:
      if (ch->hello_done.load ())
	{
	  tla_trace ("SChanEnd db=%s ch=%llu", m->db_name.c_str (), (unsigned long long) ch->id);
	}
'''),
  ('''      adoption_Manager = m;
      return NO_ERROR;
''', '''      adoption_Manager = m;
      tla_trace ("Start db=%s", db_name);
      return NO_ERROR;
'''),
  ('''      manager *m = adoption_Manager;
      if (m == NULL)
	{
	  return;
	}
      m->stopping.store (true);
''', '''      manager *m = adoption_Manager;
      if (m == NULL)
	{
	  return;
	}
      tla_trace ("Stop db=%s", m->db_name.c_str ());
      m->stopping.store (true);
'''),
])
edit("src/connection/driver_session.cpp", [
  ('#include "driver_session.hpp"\n', '#include "driver_session.hpp"\n#include "tla_trace.h"\n'),
  ('''				 HA_GET_MODE () == HA_MODE_REPLICA, css_is_ha_repl_delayed ());
''', '''				 HA_GET_MODE () == HA_MODE_REPLICA, css_is_ha_repl_delayed ());
	tla_trace ("Admit db=%s res=%s", info.db_name, deny != NULL ? "postref" : "in");
'''),
])
edit("src/broker/broker_direct.cpp", [
  ('#include "broker_direct.h"\n', '#include "broker_direct.h"\n#include "tla_trace.h"\n'),
  ('''		ch->refused_types.store (ab.refused_types);
''', '''		ch->refused_types.store (ab.refused_types);
		tla_trace ("Deliver db=%s mask=%u", ch->db_name.c_str (), ab.refused_types);
'''),
  ('''      if (it != m->channels.end () && it->second.get () == ch.get ())
	{
	  m->channels.erase (it);
	  published = true;
''', '''      if (it != m->channels.end () && it->second.get () == ch.get ())
	{
	  m->channels.erase (it);
	  published = true;
	  tla_trace ("Notice db=%s", ch->db_name.c_str ());
'''),
  ('''    adopt::hello_body hello;
    std::memset (&hello, 0, sizeof (hello));
''', '''    adopt::hello_body hello;
    tla_trace ("Dial db=%s", db_name.c_str ());
    std::memset (&hello, 0, sizeof (hello));
'''),
  ('''    m.channels[db_name] = ch;
    return ch;
''', '''    m.channels[db_name] = ch;
    tla_trace ("Publish db=%s", db_name.c_str ());
    return ch;
'''),
  ('''    return true;
  }

  /* A change or a reset goes to every server that may hold a session of this broker''', '''    tla_trace ("Park res=ackref0");
    return true;
  }

  /* A change or a reset goes to every server that may hold a session of this broker'''),
  ('''	      if ((pair.second->refused_types.load () & mine) == 0)
		{
''', '''	      if ((pair.second->refused_types.load () & mine) == 0)
		{
		  tla_trace ("Park res=acked");
'''),
  ('''	if (any)
	  {
	    return true;
''', '''	if (any)
	  {
	    tla_trace ("Park res=ackref");
	    return true;
'''),
  ('''    snprintf (message, sizeof (message), format, db_name, database_hosts (db_name).c_str ());
''', '''    snprintf (message, sizeof (message), format, db_name, database_hosts (db_name).c_str ());
    tla_trace ("Admit db=%s res=nosrv", db_name);
'''),
])
print("instrumented")
