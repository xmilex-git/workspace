#!/usr/bin/env python3
"""Apply temporary TLATRACE instrumentation on cas-fold-v2 for B5 trace validation."""
import pathlib

W = pathlib.Path("/home/cubrid/dev/cubrid-worktree/cas-fold-v2")

HELPER = '''
#include <time.h>
#include <fcntl.h>
static void
b5_tlatrace_emit (const char *env_var, const char *fmt, ...)
{
  const char *path = getenv (env_var);
  if (path == NULL || path[0] == '\\0')
    {
      return;
    }
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  long long ns = (long long) ts.tv_sec * 1000000000LL + ts.tv_nsec;
  char buf[512];
  int off = snprintf (buf, sizeof (buf), "TLATRACE %lld ", ns);
  va_list ap;
  va_start (ap, fmt);
  int n = vsnprintf (buf + off, sizeof (buf) - (size_t) off - 1, fmt, ap);
  va_end (ap);
  int len = off + (n > 0 ? n : 0);
  if (len >= (int) sizeof (buf) - 1)
    {
      len = (int) sizeof (buf) - 2;
    }
  buf[len++] = '\\n';
  int fd = open (path, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd >= 0)
    {
      (void) write (fd, buf, (size_t) len);
      close (fd);
    }
}
'''

def patch(rel, replacements):
    p = W / rel
    s = p.read_text()
    for old, new in replacements:
        assert old in s, f"target not found in {rel}: {old[:80]!r}"
        assert s.count(old) == 1, f"target not unique in {rel}: {old[:80]!r}"
        s = s.replace(old, new, 1)
    p.write_text(s)
    print(f"patched {rel}")

# 1. csql_wire.c
patch("src/executables/csql_wire.c", [
    (
        "#include <sys/time.h>",
        "#include <sys/time.h>\n#include <stdarg.h>\n" + HELPER
    ),
    (
        "  wire_Next_gen = (wire_Next_gen <= 0 || wire_Next_gen >= INT_MAX) ? 1 : wire_Next_gen + 1;\n"
        "  wire_Active_gen = wire_Next_gen;\n"
        "  pthread_mutex_unlock (&wire_Cancel_mutex);",
        "  wire_Next_gen = (wire_Next_gen <= 0 || wire_Next_gen >= INT_MAX) ? 1 : wire_Next_gen + 1;\n"
        "  wire_Active_gen = wire_Next_gen;\n"
        "  if (replay && b->len > 5 && b->buf[0] == (char) CAS_FC_CSQL_REQUEST)\n"
        "    b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"SendReq token=%u gen=%d\", wire_Token, (int) wire_Active_gen);\n"
        "  pthread_mutex_unlock (&wire_Cancel_mutex);"
    ),
    (
        "  if (saw_more && !framing_error)\n    {\n      /* keep the pager open and the request active: the next frame continues this reply */\n      free (reply);\n      goto next_frame;\n    }\n  wire_clear_active_request ();",
        "  if (saw_more && !framing_error)\n    {\n      if (replay) b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"RecvPartial token=%u\", wire_Token);\n      free (reply);\n      goto next_frame;\n    }\n  if (replay) b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"RecvFinal token=%u\", wire_Token);\n  wire_clear_active_request ();"
    ),
    (
        "  if (wire_Cancel_thread_up && gen != 0)\n    {\n      wire_Cancel_gen = gen;\n      (void) sem_post (&wire_Cancel_sem);\n    }",
        "  if (wire_Cancel_thread_up && gen != 0)\n    {\n      wire_Cancel_gen = gen;\n      b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"Sigint token=%u gen=%d\", wire_Token, (int) gen);\n      (void) sem_post (&wire_Cancel_sem);\n    }"
    ),
    (
        "  if (wire_Fd < 0 || wire_Token == 0 || active == 0 || target != active)\n    {\n      pthread_mutex_unlock (&wire_Cancel_mutex);\n      return;\n    }\n  wire_Cancel_inflight = true;",
        "  if (wire_Fd < 0 || wire_Token == 0 || active == 0 || target != active)\n    {\n      b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"CancelWakeDrop token=%u active=%d target=%d\", wire_Token, (int) active, (int) target);\n      pthread_mutex_unlock (&wire_Cancel_mutex);\n      return;\n    }\n  wire_Cancel_inflight = true;\n  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"CancelWakeSend token=%u gen=%d\", wire_Token, (int) active);"
    ),
    (
        "\t      if (wire_write_exact (fd, &header, sizeof (header)) == NO_ERROR\n"
        "\t\t  && wire_write_exact (fd, &body, sizeof (body)) == NO_ERROR)",
        "\t      b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"CancelSend token=%u sid=%u\", token, session_id);\n"
        "\t      if (wire_write_exact (fd, &header, sizeof (header)) == NO_ERROR\n"
        "\t\t  && wire_write_exact (fd, &body, sizeof (body)) == NO_ERROR)"
    ),
    (
        "  pthread_mutex_lock (&wire_Cancel_mutex);\n"
        "  wire_Cancel_inflight = false;\n"
        "  pthread_cond_broadcast (&wire_Cancel_cv);",
        "  pthread_mutex_lock (&wire_Cancel_mutex);\n"
        "  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"CancelEof token=%u\", token);\n"
        "  wire_Cancel_inflight = false;\n"
        "  pthread_cond_broadcast (&wire_Cancel_cv);"
    ),
])

# 2. cas_csql.cpp
patch("src/broker/cas_csql.cpp", [
    (
        "#include <stdlib.h>",
        "#include <stdlib.h>\n#include <stdarg.h>\n" + HELPER
    ),
    (
        "  return net_write_stream (fd, frame.data (), (int) frame.size ()) == 0;",
        "  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"SrvPartial\");\n"
        "  return net_write_stream (fd, frame.data (), (int) frame.size ()) == 0;"
    ),
    (
        "      else if (sub_code == CAS_CSQL_SUB_EXECUTE)\n\t{",
        "      else if (sub_code == CAS_CSQL_SUB_EXECUTE)\n\t{\n\t  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"SrvStart\");"
    ),
    (
        "\t  status = csql_server_execute_request (&csql_arg, &opts, text, out_fp, err_fp);",
        "\t  status = csql_server_execute_request (&csql_arg, &opts, text, out_fp, err_fp);\n"
        "\t  bool was_int = (er_errid () == ER_INTERRUPTED);\n"
        "\t  if (!was_int) { for (const auto &c : chunks) { if (c.first == CAS_CSQL_CHUNK_ERR && c.second.find (\"interrupted\") != std::string::npos) { was_int = true; break; } } }\n"
        "\t  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"SrvFinish interrupted=%d\", was_int ? 1 : 0);"
    ),
])

# 3. adoption.cpp
patch("src/connection/adoption.cpp", [
    (
        "#include <unistd.h>",
        "#include <unistd.h>\n#include <stdarg.h>\n" + HELPER
    ),
    (
        "\t      reply.cancelled = 1;\n\t    }\n\t}\n      (void) send_message (ch, msg_op::CANCEL_REPLY, &reply, sizeof (reply));",
        "\t      reply.cancelled = 1;\n\t    }\n"
        "\t  int b5_hit = (reply.cancelled && binding->tran_index != NULL_TRAN_INDEX && (binding->executing || binding->upload_open)) ? 1 : 0;\n"
        "\t  b5_tlatrace_emit (\"B5_TLATRACE_CANCEL\", \"SrvHandleCancel token=%u sid_ok=%d exec=%d up=%d cancelled=%d hit=%d\", body.token, sid_ok ? 1 : 0, binding->executing ? 1 : 0, binding->upload_open ? 1 : 0, reply.cancelled, b5_hit);\n"
        "\t  b5_tlatrace_emit (\"B5_TLATRACE_UPLOAD\", \"SrvHandleCancel token=%u sid_ok=%d exec=%d up=%d cancelled=%d hit=%d\", body.token, sid_ok ? 1 : 0, binding->executing ? 1 : 0, binding->upload_open ? 1 : 0, reply.cancelled, b5_hit);\n"
        "\t}\n      (void) send_message (ch, msg_op::CANCEL_REPLY, &reply, sizeof (reply));"
    ),
    (
        "      if (!BOOT_CSQL_CLIENT_TYPE (client_type))\n\t{\n\t  reject.reason = (std::int32_t) reject_reason::NOT_AUTHORIZED;\n\t  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n\t  return false;\n\t}",
        "      if (!BOOT_CSQL_CLIENT_TYPE (client_type))\n\t{\n\t  b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"DirectRejectEarly ch=%llu fd=%d\", (unsigned long long) ch.id, ch.fd);\n\t  reject.reason = (std::int32_t) reject_reason::NOT_AUTHORIZED;\n\t  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n\t  return false;\n\t}"
    ),
    (
        "      {\n\tstd::unique_lock<std::mutex> start_guard (start->mutex);\n\tstart->cv.wait (start_guard, [&start] { return start->tid != 0; });\n\ttoken = (std::uint32_t) start->tid;\n      }\n\n      session_params params;\n      params.client_fd = -1;",
        "      {\n\tstd::unique_lock<std::mutex> start_guard (start->mutex);\n\tstart->cv.wait (start_guard, [&start] { return start->tid != 0; });\n\ttoken = (std::uint32_t) start->tid;\n      }\n      b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"DirectPrep ch=%llu fd=%d token=%u\", (unsigned long long) ch.id, ch.fd, token);\n\n      session_params params;\n      params.client_fd = -1;"
    ),
    (
        "\t    entry.direct = true;\n\t    m.registry.emplace (token, entry);",
        "\t    entry.direct = true;\n\t    m.registry.emplace (token, entry);\n\t    b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"DirectCommit ch=%llu fd=%d token=%u\", (unsigned long long) ch.id, client_fd, token);"
    ),
    (
        "      if (refused)\n\t{\n\t  session_start_release (start, NULL);\n\t  css_decrement_num_conn ((BOOT_CLIENT_TYPE) client_type);\n\t  reject.reason = (std::int32_t) reject_reason::SHUTDOWN;\n\t  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n\t  return false;",
        "      if (refused)\n\t{\n\t  b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"DirectAbortPrep ch=%llu token=%u\", (unsigned long long) ch.id, token);\n\t  session_start_release (start, NULL);\n\t  css_decrement_num_conn ((BOOT_CLIENT_TYPE) client_type);\n\t  reject.reason = (std::int32_t) reject_reason::SHUTDOWN;\n\t  (void) send_message (ch, msg_op::HANDOFF_REJECT, &reject, sizeof (reject));\n\t  return false;"
    ),
    (
        "      {\n\tstd::lock_guard<std::mutex> guard (ch->send_mutex);\n\tif (ch->fd >= 0)\n\t  {\n\t    close (ch->fd);\n\t    ch->fd = -1;\n\t  }\n      }",
        "      {\n\tstd::lock_guard<std::mutex> guard (ch->send_mutex);\n\tif (ch->fd >= 0)\n\t  {\n\t    close (ch->fd);\n\t    ch->fd = -1;\n\t  }\n\telse\n\t  {\n\t    b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"ChannelExitAfterTransfer ch=%llu\", (unsigned long long) ch->id);\n\t  }\n      }"
    ),
    (
        "\t    else\n\t      {\n\t\tch->id = m->next_channel_id++;\n\t\tm->channels.emplace (ch->id, ch);\n\t      }",
        "\t    else\n\t      {\n\t\tch->id = m->next_channel_id++;\n\t\tm->channels.emplace (ch->id, ch);\n\t\tb5_tlatrace_emit (\"B5_TLATRACE_FD\", \"Accept ch=%llu fd=%d\", (unsigned long long) ch->id, fd);\n\t      }"
    ),
    (
        "      if (!found || direct)\n\t{\n\t  m->active_finishers.fetch_sub (1);\n\t  return;\n\t}",
        "      if (found && direct)\n\t{\n\t  b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"SessUnregister token=%u direct_sess_end=0\", token);\n\t}\n      if (!found || direct)\n\t{\n\t  m->active_finishers.fetch_sub (1);\n\t  return;\n\t}"
    ),
    (
        "      m->stopping.store (true);\n\n      /* wake the accept thread */",
        "      m->stopping.store (true);\n      b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopBegin\");\n\n      /* wake the accept thread */"
    ),
    (
        "\t    if (pair.second->fd >= 0)\n\t      {\n\t\tshutdown (pair.second->fd, SHUT_RDWR);\n\t      }\n\t  }\n      }",
        "\t    if (pair.second->fd >= 0)\n\t      {\n\t\tshutdown (pair.second->fd, SHUT_RDWR);\n\t      }\n\t  }\n      }\n      b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopShutChannels\");"
    ),
    (
        "\tdrained = m->registry_cv.wait_for (lock, std::chrono::seconds (wait_secs),\n\t\t\t\t\t   [m] { return m->registry.empty (); });",
        "\tb5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopShutRegistry\");\n\tdrained = m->registry_cv.wait_for (lock, std::chrono::seconds (wait_secs),\n\t\t\t\t\t   [m] { return m->registry.empty (); });\n\tif (drained) b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopWaitReg\");"
    ),
    (
        "      while (m->active_finishers.load () > 0)\n\t{\n\t  std::this_thread::sleep_for (std::chrono::milliseconds (10));\n\t}",
        "      while (m->active_finishers.load () > 0)\n\t{\n\t  std::this_thread::sleep_for (std::chrono::milliseconds (10));\n\t}\n      b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopWaitFinishers\");"
    ),
    (
        "      channels.clear ();\n\n      unlink (m->socket_path.c_str ());",
        "      channels.clear ();\n      b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"StopJoinChannels\");\n\n      unlink (m->socket_path.c_str ());"
    ),
])

# 4. driver_session.cpp
patch("src/connection/driver_session.cpp", [
    (
        "#include <unistd.h>",
        "#include <unistd.h>\n#include <stdarg.h>\n" + HELPER
    ),
    (
        "      close (params.client_fd);\n    }",
        "      close (params.client_fd);\n      if (params.direct) b5_tlatrace_emit (\"B5_TLATRACE_FD\", \"SessFinishClose token=%u fd=%d\", params.token, params.client_fd);\n    }"
    ),
])

# 5. cas_dispatch.c: a driver's requests (B5_TLATRACE_UPLOAD)
patch("src/broker/cas_dispatch.c", [
    (
        "#include <unistd.h>",
        "#include <unistd.h>\n#include <stdarg.h>\n" + HELPER
    ),
    (
        "  cubconn::adoption::registry_request_begin ();\n",
        "  cubconn::adoption::registry_request_begin ();\n  b5_tlatrace_emit (\"B5_TLATRACE_UPLOAD\", \"DrvStart fc=%d up=%d\", (int) func_code, ux_stream_is_open () ? 1 : 0);\n"
    ),
    (
        "  cubconn::adoption::registry_request_end (tm_Tran_index, ux_stream_is_open ());\n  cubconn::adoption::registry_histogram_processed ();",
        "  b5_tlatrace_emit (\"B5_TLATRACE_UPLOAD\", \"DrvFinish fc=%d up=%d err=%d\", (int) func_code, ux_stream_is_open () ? 1 : 0, (int) err_info.err_number);\n  cubconn::adoption::registry_request_end (tm_Tran_index, ux_stream_is_open ());\n  cubconn::adoption::registry_histogram_processed ();"
    ),
])
print("ALL PATCHED")
