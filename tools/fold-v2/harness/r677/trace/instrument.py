# TLATRACE instrumentation for docs/tla/CBRD-27430-I9 (scratch worktree only; adds lines only).
# usage: python3 instrument.py <worktree>
# Every process appends "TLATRACE <ns> <pid> <tid> <Action> k=v ..." to $CUBRID_TLATRACE_OUT; events.py turns the
# file into the events of one model (LogUnit: the L* and plain actions; CrashSql: the K* actions).
import sys
W = sys.argv[1]

HDR = r'''/* scratch TLATRACE helper (CBRD-27430 I9 trace validation) */
#ifndef _TLA_TRACE_H_
#define _TLA_TRACE_H_
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <sys/syscall.h>
static inline void
tla_trace (const char *fmt, ...)
{
  const char *path = getenv ("CUBRID_TLATRACE_OUT");
  char buf[1024];
  int n;
  va_list ap;
  int fd;
  struct timespec ts;
  if (path == NULL || path[0] == '\0')
    {
      return;
    }
  clock_gettime (CLOCK_MONOTONIC, &ts);
  n = snprintf (buf, sizeof (buf), "TLATRACE %lld %d %ld ", (long long) ts.tv_sec * 1000000000LL + ts.tv_nsec,
		(int) getpid (), (long) syscall (SYS_gettid));
  va_start (ap, fmt);
  n += vsnprintf (buf + n, sizeof (buf) - n - 1, fmt, ap);
  va_end (ap);
  buf[n++] = '\n';
  fd = open (path, O_WRONLY | O_APPEND | O_CREAT, 0644);
  if (fd >= 0)
    {
      (void) write (fd, buf, n);
      close (fd);
    }
}
#endif
'''
open(f"{W}/src/base/tla_trace.h", "w").write(HDR)

FAILED = []


def edit(path, pairs):
    p = f"{W}/{path}"
    s = open(p).read()
    bad = 0
    for o, n in pairs:
        if s.count(o) != 1:
            print("ANCHOR", path, s.count(o), repr(o[:160]))
            bad += 1
            continue
        assert o in n, (path, "not additive", o[:80])
        s = s.replace(o, n)
    if bad:
        FAILED.append(path)
    else:
        open(p, "w").write(s)


def after(o, add):
    return (o, o + add)


def before(o, add):
    return (o, add + o)


# ---------------------------------------------------------------- broker_changer
edit("src/broker/broker_admin_pub.c", [
  after('#include "broker_admin_pub.h"\n', '#include "tla_trace.h"\nstatic int tla_sql_count0;\n'),
  after('  assert (shm_as_p->num_appl_server <= APPL_SERVER_NUM_LIMIT);\n\n  if (br_info_p->shard_flag == ON)\n    {\n      shm_proxy_p = (T_SHM_PROXY *) uw_shm_open (br_info_p->proxy_shm_id, SHM_PROXY, SHM_MODE_ADMIN);\n',
        '      tla_sql_count0 = 0;\n'),
  before('  if (br_info_p->direct_handoff == ON && as_number > 0)\n',
         '  tla_sql_count0 = shm_as_p->sql_log_change_count;\n'),
  before('  if (br_info_p->direct_handoff == ON\n      && admin_session_control (br_info_p->appl_server_shm_id, BRD_CONTROL_CONFIG, NULL) < 0)\n',
         '  if (br_info_p->direct_handoff == ON)\n    {\n      tla_trace ("AChange sql=%d", shm_as_p->sql_log_change_count != tla_sql_count0 ? 1 : 0);\n    }\n'),
  before('  result = admin_session_control (shm_key, BRD_CONTROL_SESSION_LOG, &body);\n',
         '  tla_trace ("ATarget sid=%d", body.log_index);\n'),
])

# ---------------------------------------------------------------- broker
edit("src/broker/broker_direct.cpp", [
  after('#include "broker_direct.h"\n', '#include "tla_trace.h"\n'),
  after('    m->sql_log_seen = shm_appl->sql_log_change_count;\n',
        '    tla_trace ("BInit q=%llu", (unsigned long long) m->sql_log_seq);\n'),
  after('    snprintf (config.sql_log_client_ip, sizeof (config.sql_log_client_ip), "%s", shm->sql_log_client_ip);\n',
        '    tla_trace ("Snap q=%llu sq=%llu c=%d", (unsigned long long) config.seq, (unsigned long long) config.sql_log_seq, (int) m.sql_log_seen);\n'),
  after('	  log_body.seq = ++m.config_seq;\n',
        '	  tla_trace ("SnapT q=%llu sid=%d", (unsigned long long) log_body.seq, session_log->log_index);\n'),
  before('		std::int32_t result = control_broadcast (*m, op, NULL);\n',
         '		if (op != BRD_CONTROL_RESET)\n		  {\n		    tla_trace ("CStart kind=C sid=0");\n		  }\n'),
  before('		std::int32_t result = control_broadcast (*m, op, &session_log);\n',
         '		tla_trace ("CStart kind=T sid=%d", session_log.log_index);\n'),
  before('	adopt::msg_header header;\n	adopt::session_change_reply reply = { 0 };\n', '	tla_trace ("CSend");\n'),
  after('	    || (adopt::msg_op) header.op != adopt::msg_op::SESSION_CONFIG_REPLY || header.length != sizeof (reply))\n	  {\n',
        '	    tla_trace ("CTimeout");\n'),
  after('	affected += reply.affected;\n', '	tla_trace ("CReply");\n'),
  before('    return incomplete ? -1 : affected;\n',
         '    if (op != BRD_CONTROL_RESET)\n      {\n	tla_trace ("CDone aff=%d ok=%d", affected, incomplete ? 0 : 1);\n      }\n'),
])

# ---------------------------------------------------------------- server: adoption
edit("src/connection/adoption.cpp", [
  after('#include "cas_dispatch.h"	// cas_server_speaker_boot_init\n', '#include "tla_trace.h"\n'),
  # registry_publish_stats: the first publication gives the binding the session's log number
  before('	  stats = row;\n	  stats.status = in_tran',
         '	  if (!current_session->stats_published)\n	    {\n	      tla_trace ("SLogin tok=%u sid=%d", current_session_token, row.log_index);\n	    }\n'),
  # registry_take_config
  after('      if (current_session == nullptr || !current_session->config_changed.exchange (false))\n	{\n	  return false;\n	}\n',
        '      tla_trace ("TClear tok=%u", current_session_token);\n'),
  after('      own = current_session->log_own;\n',
        '      tla_trace ("TRead tok=%u q=%llu oq=%llu", current_session_token, (unsigned long long) config.seq, (unsigned long long) own.seq);\n'),
  # handle_session_config
  after('	  session_config &latest = m.latest_config[ch.broker_name];\n',
        '	  tla_trace ("HBegin kind=C q=%llu", (unsigned long long) config.seq);\n'),
  after('		if (config.seq <= binding.config.seq)\n		  {\n',
        '		    tla_trace ("HWrite tok=%u take=0", pair.first);\n'),
  after('		binding.config = config;\n', '		tla_trace ("HWrite tok=%u take=1", pair.first);\n'),
  # handle_session_log
  after('      session_change_reply reply = { 0 };\n      if (body.log_index > 0)\n	{\n	  std::lock_guard<std::mutex> guard (m.registry_mutex);\n',
        '	  tla_trace ("HBegin kind=T q=%llu", (unsigned long long) body.seq);\n'),
  after('		if (body.seq <= binding.log_own.seq)\n		  {\n',
        '		    tla_trace ("HWrite tok=%u take=0", pair.first);\n'),
  after('		binding.log_own.sql_log_mode = body.sql_log_mode;\n', '		tla_trace ("HWrite tok=%u take=1", pair.first);\n'),
])
# the two flag stores and the two ends: the same text twice in the file, so by position
p = f"{W}/src/connection/adoption.cpp"
s = open(p).read()
flag = '	      binding.config_changed.store (true);\n'
if s.count(flag) != 2:
    print("ANCHOR adoption.cpp flag", s.count(flag)); FAILED.append("adoption.cpp flag")
else:
    s = s.replace(flag, flag + '	      tla_trace ("HFlag tok=%u", pair.first);\n')
end_c = '''	      binding.config_changed.store (true);
	      tla_trace ("HFlag tok=%u", pair.first);
	    }
	}
      catch (const std::bad_alloc &)
'''
end_t = '''	      binding.config_changed.store (true);
	      tla_trace ("HFlag tok=%u", pair.first);
	    }
	}
      (void) send_message (ch, msg_op::SESSION_CONFIG_REPLY, &reply, sizeof (reply));
'''
if s.count(end_c) != 1 or s.count(end_t) != 1:
    print("ANCHOR adoption.cpp end", s.count(end_c), s.count(end_t)); FAILED.append("adoption.cpp end")
else:
    s = s.replace(end_c, end_c.replace('	    }\n	}\n      catch', '	    }\n	  tla_trace ("HEnd");\n	}\n      catch'))
    s = s.replace(end_t, end_t.replace('	    }\n	}\n      (void) send_message', '	    }\n	  tla_trace ("HEnd");\n	}\n      (void) send_message'))
    open(p, "w").write(s)

# ---------------------------------------------------------------- server: session thread
edit("src/connection/driver_session.cpp", [
  after('#include "driver_session.hpp"\n', '#include "tla_trace.h"\n'),
  after('				     params.broker_name.c_str (), client_ip_str, &params.config);\n',
        '      tla_trace ("SStart tok=%u q=%llu sq=%llu direct=%d", params.token, (unsigned long long) params.config.seq, (unsigned long long) params.config.sql_log_seq, params.direct ? 1 : 0);\n'),
])

# ---------------------------------------------------------------- server: crash slots
edit("src/broker/cas_server_support.cpp", [
  after('#include "cas_dispatch.h"	/* the server-support API declarations */\n', '#include "tla_trace.h"\n'),
  after('	  && slot->in_use.compare_exchange_strong (unused, 1, std::memory_order_acq_rel))\n	{\n',
        '	  tla_trace ("KAcquire n=%p", (void *) slot);\n'),
  after('      slot->in_use.store (1, std::memory_order_relaxed);\n',
        '      tla_trace ("KAlloc n=%p", (void *) slot);\n'),
  after('      while (!cas_Crash_slots.compare_exchange_weak (slot->next, slot, std::memory_order_acq_rel))\n	{\n	}\n',
        '      tla_trace ("KPush n=%p", (void *) slot);\n'),
  after('  snprintf (slot->broker_name, sizeof (slot->broker_name), "%s", broker);\n',
        '  tla_trace ("KIdentify n=%p", (void *) slot);\n'),
  before('      cas_Crash_slot->in_use.store (0, std::memory_order_release);\n',
         '      tla_trace ("KRelease n=%p", (void *) cas_Crash_slot);\n'),
  before('  slot->sql.store (sql, std::memory_order_relaxed);\n', '  tla_trace ("KBegin pub=1");\n'),
  before('  slot->sql_size.store (sql_size, std::memory_order_release);\n', '  tla_trace ("KPubPtr");\n'),
  after('  slot->sql_size.store (sql_size, std::memory_order_release);\n', '  tla_trace ("KPubLen");\n'),
  before('      slot->sql_size.store (0, std::memory_order_release);\n      slot->bind_size.store (0, std::memory_order_relaxed);\n',
         '      const bool tla_published = slot->sql_size.load (std::memory_order_relaxed) != 0;\n'),
  after('      slot->sql_size.store (0, std::memory_order_release);\n      slot->bind_size.store (0, std::memory_order_relaxed);\n',
        '      if (tla_published)\n	{\n	  tla_trace ("KClear");\n	}\n'),
  # the handler
  after('  if (pipe (pipe_fd) != 0)\n    {\n      return;\n    }\n', '  tla_trace ("KCrash");\n'),
  after('  for (cas_crash_slot *slot = cas_Crash_slots.load (std::memory_order_acquire); slot != nullptr; slot = slot->next)\n    {\n',
        '      tla_trace ("KPick n=%p", (void *) slot);\n      tla_trace ("KInUse use=%d", slot->in_use.load (std::memory_order_acquire) != 0 ? 1 : 0);\n'),
  after('      const int sql_size = slot->sql_size.load (std::memory_order_acquire);\n',
        '      tla_trace ("KLen len=%d", sql_size > 0 ? 1 : 0);\n'),
  after('      const char *sql = slot->sql.load (std::memory_order_relaxed);\n', '      tla_trace ("KPtr");\n'),
  after('      int copied = cas_server_crash_copy (pipe_fd, copy, sql, std::min (sql_size, CAS_CRASH_COPY_MAX));\n',
        '      tla_trace ("KCopy ok=%d", copied == std::min (sql_size, CAS_CRASH_COPY_MAX) ? 1 : 0);\n'),
  before('  close (pipe_fd[0]);\n  close (pipe_fd[1]);\n}', '  tla_trace ("KDone");\n'),
])

# the statements a session does not publish: a password, at a compile and at an execution
edit("src/broker/cas_function.c", [
  after('#include "cas_dispatch.h"\n', '#include "tla_trace.h"\n'),
])
p = f"{W}/src/broker/cas_function.c"
s = open(p).read()
skip_c = '''  if (!crash_sql_may_hold_password (effective_sql, effective_size - 1))
    {
      CRASH_SQL_BEGIN (effective_sql, effective_size - 1, argv, 0, 0);
    }
'''
skip_e = '''	  {
	    CRASH_SQL_BEGIN (srv_handle->sql_stmt, (int) strlen (srv_handle->sql_stmt), argv, bind_value_index, argc);
	  }
'''
if s.count(skip_c) != 1 or s.count(skip_e) != 1:
    print("ANCHOR cas_function.c skip", s.count(skip_c), s.count(skip_e)); FAILED.append("cas_function.c")
else:
    s = s.replace(skip_c, skip_c + '  else\n    {\n      tla_trace ("KBegin pub=0");\n    }\n')
    s = s.replace(skip_e, skip_e + '	else if (srv_handle->sql_stmt != NULL)\n	  {\n	    tla_trace ("KBegin pub=0");\n	  }\n')
    open(p, "w").write(s)

# registry_session_finished: the entry is erased
p = f"{W}/src/connection/adoption.cpp"
s = open(p).read()
fin = '    registry_session_finished (std::uint32_t token)\n    {\n'
if s.count(fin) != 1:
    print("ANCHOR adoption.cpp finished", s.count(fin)); FAILED.append("adoption.cpp finished")
else:
    s = s.replace(fin, fin + '      tla_trace ("SFinish tok=%u", token);\n')
    open(p, "w").write(s)

print("FAILED", FAILED)
