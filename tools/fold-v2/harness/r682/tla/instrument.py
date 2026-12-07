#!/usr/bin/env python3
"""Temporary TLATRACE instrumentation of the remote adoption path (map ticket #682) for trace validation of
docs/tla/CBRD-27430-remote MasterAdopt. Usage: instrument.py <worktree>. Events go to the file named by
R682_TLATRACE with CLOCK_MONOTONIC stamps; R682_TLA_PREP_SLEEP_MS widens the window between Prep and Commit.
Undo with `git checkout -- src` in the worktree."""
import pathlib, sys

W = pathlib.Path(sys.argv[1])

def helper(static):
    return '''
#include <time.h>
#include <fcntl.h>
#include <stdarg.h>
#include <netinet/in.h>
#include <sys/socket.h>
%svoid
r682_tlatrace (const char *fmt, ...)
{
  const char *path = getenv ("R682_TLATRACE");
  if (path == NULL || path[0] == '\\0')
    {
      return;
    }
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  char buf[256];
  int off = snprintf (buf, sizeof (buf), "TLATRACE %%lld ", (long long) ts.tv_sec * 1000000000LL + ts.tv_nsec);
  va_list ap;
  va_start (ap, fmt);
  int n = vsnprintf (buf + off, sizeof (buf) - (size_t) off - 1, fmt, ap);
  va_end (ap);
  int len = off + (n > 0 ? n : 0);
  buf[len++] = '\\n';
  int fd = open (path, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd >= 0)
    {
      (void) write (fd, buf, (size_t) len);
      close (fd);
    }
}
%sint
r682_peer_port (int fd)
{
  struct sockaddr_in a;
  socklen_t l = sizeof (a);
  return getpeername (fd, (struct sockaddr *) &a, &l) == 0 ? (int) ntohs (a.sin_port) : 0;
}
''' % (static, static)

def patch(rel, reps):
    p = W / rel
    s = p.read_text()
    for old, new in reps:
        assert s.count(old) == 1, f"{rel}: {s.count(old)} x {old[:70]!r}"
        s = s.replace(old, new, 1)
    p.write_text(s)
    print("patched", rel)

DECL = '\nextern void r682_tlatrace (const char *fmt, ...);\nextern int r682_peer_port (int fd);\n'

patch("src/executables/master.c", [
    ("#include <stdio.h>\n", "#include <stdio.h>\n#include <unistd.h>\n" + helper("static ")),
    ("	case FOLD_REQUEST:	/* a thin tool, a thin csql or a log receiver of another host */\n"
     "	  css_send_to_existing_server (conn, rid, SERVER_START_FOLD_CLIENT);\n",
     "	case FOLD_REQUEST:	/* a thin tool, a thin csql or a log receiver of another host */\n"
     "	  {\n	    int r682_port = r682_peer_port (fd);\n"
     "	    r682_tlatrace (\"ToolConnect port=%d\", r682_port);\n"
     "	    css_send_to_existing_server (conn, rid, SERVER_START_FOLD_CLIENT);\n"
     "	    r682_tlatrace (\"MasterDone port=%d\", r682_port);\n	  }\n"),
    ("		  if (css_send_new_request_to_server (temp->fd, conn->fd, rid, request, client_type))\n		    {\n",
     "		  if (css_send_new_request_to_server (temp->fd, conn->fd, rid, request, client_type))\n		    {\n"
     "		      if (request == SERVER_START_FOLD_CLIENT) r682_tlatrace (\"MasterTransfer port=%d\", r682_peer_port (conn->fd));\n"),
])

patch("src/connection/adoption.cpp", [
    ("#include \"memory_wrapper.hpp\"\n", helper("") + "#include \"memory_wrapper.hpp\"\n"),
    ("      bool remote = false;	/* a socket cub_master handed over: one frame, a DIRECT_CONNECT or a CANCEL */\n",
     "      bool remote = false;	/* a socket cub_master handed over: one frame, a DIRECT_CONNECT or a CANCEL */\n"
     "      int trace_port = 0;\n      bool trace_aborted = false;\n"),
    ("		  ch->remote = true;\n",
     "		  ch->remote = true;\n		  ch->trace_port = r682_peer_port (fd);\n"
     "		  r682_tlatrace (\"RecvInsert port=%d fd=%d\", ch->trace_port, fd);\n"),
    ("      if (refuse != (reject_reason) 0)\n	{\n	  msg_header header;\n	  reject_body reject;\n",
     "      if (refuse != (reject_reason) 0)\n	{\n	  msg_header header;\n	  reject_body reject;\n"
     "	  r682_tlatrace (\"RecvRefuse port=%d fd=%d\", r682_peer_port (fd), fd);\n"),
    ("      {\n	std::lock_guard<std::mutex> guard (ch->send_mutex);\n	if (ch->fd >= 0)\n	  {\n	    close (ch->fd);\n	    ch->fd = -1;\n	  }\n      }\n      ch->dead.store (true);\n",
     "      {\n	std::lock_guard<std::mutex> guard (ch->send_mutex);\n"
     "	if (ch->remote && !ch->trace_aborted) r682_tlatrace (ch->fd >= 0 ? \"ChanEnd port=%d\" : \"ChanExit port=%d\", ch->trace_port);\n"
     "	if (ch->fd >= 0)\n	  {\n	    close (ch->fd);\n	    ch->fd = -1;\n	  }\n      }\n      ch->dead.store (true);\n"),
    ("      binding->config = params.config;\n      if (ch.remote)\n	{\n",
     "      binding->config = params.config;\n      if (ch.remote)\n	{\n"
     "	  r682_tlatrace (\"Prep port=%d\", ch.trace_port);\n"
     "	  if (getenv (\"R682_TLA_PREP_SLEEP_MS\") != NULL) usleep (1000 * (useconds_t) atoi (getenv (\"R682_TLA_PREP_SLEEP_MS\")));\n"),
    ("	    entry.direct = true;\n	    m.registry.emplace (token, entry);\n",
     "	    entry.direct = true;\n	    m.registry.emplace (token, entry);\n"
     "	    if (ch.remote) r682_tlatrace (\"Commit port=%d token=%u\", ch.trace_port, token);\n"),
    ("      if (refused)\n	{\n	  session_start_release (start, NULL);\n	  css_decrement_num_conn ((BOOT_CLIENT_TYPE) client_type);\n	  reject.reason = (std::int32_t) reject_reason::SHUTDOWN;\n	  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n	  return false;\n	}\n\n      session_start_release (start, &params);\n      return true;",
     "      if (refused)\n	{\n	  if (ch.remote) { r682_tlatrace (\"AbortPrep port=%d\", ch.trace_port); ch.trace_aborted = true; }\n	  session_start_release (start, NULL);\n	  css_decrement_num_conn ((BOOT_CLIENT_TYPE) client_type);\n	  reject.reason = (std::int32_t) reject_reason::SHUTDOWN;\n	  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n	  return false;\n	}\n\n      session_start_release (start, &params);\n      return true;"),
    ("	    direct = it->second.direct;\n	    m->registry.erase (it);\n",
     "	    direct = it->second.direct;\n	    if (direct) r682_tlatrace (\"SessUnregister token=%u\", token);\n	    m->registry.erase (it);\n"),
    ("      if (!found || direct)\n	{\n	  m->active_finishers.fetch_sub (1);\n",
     "      if (!found || direct)\n	{\n	  if (found) r682_tlatrace (\"SessSignOff token=%u\", token);\n	  m->active_finishers.fetch_sub (1);\n"),
    ("      m->stopping.store (true);\n\n      /* wake the accept thread */",
     "      m->stopping.store (true);\n      r682_tlatrace (\"StopBegin\");\n\n      /* wake the accept thread */"),
    ("      /* wake every adopted session (their loops block on the client fd) and",
     "      r682_tlatrace (\"StopShutChannels\");\n      /* wake every adopted session (their loops block on the client fd) and"),
    ("	drained = m->registry_cv.wait_for (lock,",
     "	r682_tlatrace (\"StopShutRegistry\");\n	drained = m->registry_cv.wait_for (lock,"),
    ("      /* a sign-off may still be inside the manager after its registry erase",
     "      r682_tlatrace (\"StopWaitReg\");\n      /* a sign-off may still be inside the manager after its registry erase"),
    ("      /* join the channel threads outside channels_mutex:",
     "      r682_tlatrace (\"StopWaitFinishers\");\n      /* join the channel threads outside channels_mutex:"),
    ("      unlink (m->socket_path.c_str ());\n      adoption_Manager = NULL;\n      delete m;",
     "      r682_tlatrace (\"StopJoinFree\");\n      unlink (m->socket_path.c_str ());\n      adoption_Manager = NULL;\n      delete m;"),
])

patch("src/connection/driver_session.cpp", [
    ("#include \"memory_wrapper.hpp\"\n", DECL + "#include \"memory_wrapper.hpp\"\n"),
    ("	  ssl_client = false;\n	}\n      close (params.client_fd);\n",
     "	  ssl_client = false;\n	}\n      close (params.client_fd);\n      if (params.remote) r682_tlatrace (\"SessClose token=%u\", params.token);\n"),
])

patch("src/connection/server_support.c", [
    ("  if (!connector.run (port_id, name))\n",
     "  if (!(connector.run (port_id, name) ? (r682_tlatrace (\"LoopExit\"), true) : (r682_tlatrace (\"LoopExit\"), false)))\n"),
    ("  cubconn::adoption::stop ();\n", "  cubconn::adoption::stop ();\n  r682_tlatrace (\"ProcClose\");\n"),
    ("#include \"master_connector.hpp\"\n", "#include \"master_connector.hpp\"\n" + DECL),
])

patch("src/connection/master_connector.cpp", [
    ("#include \"adoption.hpp\"\n", "#include \"adoption.hpp\"\n" + DECL),
    ("    m_master_state = master_state::ESTABLISHED;\n", "    m_master_state = master_state::ESTABLISHED;\n    r682_tlatrace (\"LinkUp\");\n"),
    ("    if ((m_master_state == master_state::WAIT_RESPONSE || m_master_state == master_state::ESTABLISHED)\n	&& m_context.m_conn)\n      {\n",
     "    if ((m_master_state == master_state::WAIT_RESPONSE || m_master_state == master_state::ESTABLISHED)\n	&& m_context.m_conn)\n      {\n	if (m_master_state == master_state::ESTABLISHED) r682_tlatrace (\"LinkDown\");\n"),
])
