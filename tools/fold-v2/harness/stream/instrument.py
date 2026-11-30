#!/usr/bin/env python3
"""Add-only TLATRACE instrumentation for docs/tla/CBRD-27430-stream/ (scratch worktree only).
usage: python3 instrument.py <worktree>
Appends "TLATRACE <ns> <pid> <Event> k=v ..." to $CUBRID_TLATRACE_OUT.
Strictly add-only: git diff | /usr/bin/grep -E '^-[^-]' must be empty.
"""
import sys

W = sys.argv[1]

HDR = r'''/* scratch TLATRACE helper (CBRD-27430 stream trace validation) */
#ifndef _TLA_TRACE_H_
#define _TLA_TRACE_H_
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
static inline long long
tla_now (void)
{
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  return (long long) ts.tv_sec * 1000000000LL + ts.tv_nsec;
}
static inline void
tla_trace_at (long long ns, const char *fmt, ...)
{
  const char *path = getenv ("CUBRID_TLATRACE_OUT");
  char buf[1024];
  int n;
  va_list ap;
  int fd;
  if (path == NULL || path[0] == '\0')
    {
      return;
    }
  n = snprintf (buf, sizeof (buf), "TLATRACE %lld %d ", ns, (int) getpid ());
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
#define tla_trace(...) tla_trace_at (tla_now (), __VA_ARGS__)
#endif
'''

open(f"{W}/src/base/tla_trace.h", "w").write(HDR)


def insert_after(path, anchor, addition):
    p = f"{W}/{path}"
    s = open(p).read()
    cnt = s.count(anchor)
    assert cnt == 1, (path, cnt, anchor[:120])
    s = s.replace(anchor, anchor + addition)
    open(p, "w").write(s)


def insert_before(path, anchor, addition):
    p = f"{W}/{path}"
    s = open(p).read()
    cnt = s.count(anchor)
    assert cnt == 1, (path, cnt, anchor[:120])
    s = s.replace(anchor, addition + anchor)
    open(p, "w").write(s)


# 1. src/connection/driver_session.cpp: Begin / Resume / Yield / Disconnect
insert_after(
    "src/connection/driver_session.cpp",
    '#include "trigger_manager.h"\t// tr_set_execution_state\n',
    '#include "tla_trace.h"\n',
)
insert_after(
    "src/connection/driver_session.cpp",
    '      as_info->session_id = db_get_session_id ();\n',
    '      tla_trace ("%s sid=%u cid=%d", resumed ? "O_Resume" : "O_Begin", (unsigned) as_info->session_id, conn->client_id);\n',
)
insert_after(
    "src/connection/driver_session.cpp",
    '\t  db_set_keep_session (yielded);\n\t  (void) ux_end_session ();\n',
    '\t  if (yielded)\n\t    {\n\t      tla_trace ("O_Yield sid=%u cid=%d up=%d dl=%d", (unsigned) as_info->session_id, conn != NULL ? conn->client_id : 0, stream_from_is_open () ? 1 : 0, stream_from_holds_download () ? 1 : 0);\n\t    }\n',
)
insert_after(
    "src/connection/driver_session.cpp",
    '\t      ux_stream_reset ();\n',
    '\t      tla_trace ("O_Disconnect sid=%u cid=%d", (unsigned) as_info->session_id, conn != NULL ? conn->client_id : 0);\n',
)

# 2. src/session/session.c: Expire + B_Unuse
insert_after(
    "src/session/session.c",
    '#include "client_session_context.hpp"\n',
    '#include "tla_trace.h"\n',
)
insert_after(
    "src/session/session.c",
    '\t  /* Destroy the session related resources like session parameters */\n\t  (void) session_state_uninit (state);\n',
    '#if defined (SERVER_MODE)\n\t  tla_trace ("O_Expire sid=%u", (unsigned) expired_sid_buffer[sid_index]);\n#endif\n',
)
insert_before(
    "src/session/session.c",
    '      if (held->stream_abort_pending)\n\t{\n\t  pending = held->stream_session_p;\n',
    '#if defined (SERVER_MODE)\n      tla_trace ("B_Unuse sid=%u pend=%d srv_up=%d", (unsigned) held->id, held->stream_abort_pending ? 1 : 0, held->stream_session_p != NULL ? 1 : 0);\n#endif\n',
)

# 3. src/object/client_session_context.cpp: Teardown free of stream_downloads
insert_after(
    "src/object/client_session_context.cpp",
    '#include "network_interface_cl.h"\t// stream_from_final\n',
    '#include "tla_trace.h"\n',
)
insert_before(
    "src/object/client_session_context.cpp",
    '  stream_from_final ();\n',
    '  tla_trace ("O_TeardownBuf had_buf=%d", ctx->stream_downloads != NULL ? 1 : 0);\n',
)

# 4. src/connection/adoption.cpp: B_EnvCancel
insert_after(
    "src/connection/adoption.cpp",
    '#include "driver_session.hpp"\n',
    '#include "tla_trace.h"\n',
)
insert_after(
    "src/connection/adoption.cpp",
    '\t  (void) logtb_set_tran_index_interrupt (NULL, pin.tran_index, true);\n',
    '\t  tla_trace ("B_EnvCancel sid=%u", (unsigned) body.session_id);\n',
)

# 5. src/broker/cas_dispatch.c: B_Dispatch + O_PostReq
insert_after(
    "src/broker/cas_dispatch.c",
    '#include "query_replace.h"\n',
    '#if defined (SERVER_MODE)\n#include "tla_trace.h"\n#endif\n',
)
insert_before(
    "src/broker/cas_dispatch.c",
    '  if (!ux_stream_is_open ())\n    {\n      db_set_interrupt (0);\n    }\n',
    '#if defined (SERVER_MODE)\n  bool tla_was_up_open = ux_stream_is_open ();\n#endif\n',
)
insert_after(
    "src/broker/cas_dispatch.c",
    '  if (argc < 0)\n    {\n      FREE_MEM (read_msg);\n      net_write_error (sock_fd, req_info->client_version, req_info->driver_info, cas_msg_header.info_ptr, cas_info_size,\n\t\t       CAS_ERROR_INDICATOR, CAS_ER_COMMUNICATION, NULL);\n      return FN_CLOSE_CONN;\n    }\n',
    '#if defined (SERVER_MODE)\n  if (func_code >= CAS_FC_STREAM_SEND_DATA && func_code <= CAS_FC_STREAM_RELEASE)\n    {\n      tla_trace ("B_Dispatch sid=%u fc=%d cl_up=%d cleared=%d", (unsigned) as_info->session_id, (int) func_code, tla_was_up_open ? 1 : 0, tla_was_up_open ? 0 : 1);\n    }\n#endif\n',
)
insert_before(
    "src/broker/cas_dispatch.c",
    '  as_info->log_msg[0] = \'\\0\';\n  if (as_info->con_status == CON_STATUS_IN_TRAN)\n',
    '#if defined (SERVER_MODE)\n  if (func_code == CAS_FC_END_TRAN || (func_code >= CAS_FC_STREAM_SEND_DATA && func_code <= CAS_FC_STREAM_RELEASE))\n    {\n      tla_trace ("O_PostReq sid=%u fc=%d in_tran=%d up=%d dl=%d", (unsigned) as_info->session_id, (int) func_code, as_info->con_status == CON_STATUS_IN_TRAN ? 1 : 0, stream_from_is_open () ? 1 : 0, stream_from_holds_download () ? 1 : 0);\n    }\n#endif\n',
)

# 6. src/broker/cas_function.c: O_EndTran
insert_after(
    "src/broker/cas_function.c",
    '#include "cas_execute.h"\n',
    '#if defined (SERVER_MODE)\n#include "tla_trace.h"\n#endif\n',
)
insert_after(
    "src/broker/cas_function.c",
    '  err_code = ux_end_tran ((char) tran_type, false, false);\n',
    '#if defined (SERVER_MODE)\n  tla_trace ("O_EndTran sid=%u commit=%d rc=%d", (unsigned) as_info->session_id, tran_type == CCI_TRAN_COMMIT ? 1 : 0, err_code);\n#endif\n',
)

# 7. src/broker/cas_execute.c: O_UploadOpen / O_UploadEnd / O_DownloadOpen / O_DownloadOp
insert_after(
    "src/broker/cas_execute.c",
    '#include "network_interface_cl.h"\n',
    '#if defined (SERVER_MODE)\n#include "tla_trace.h"\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '  else\n    {\n      stream_Deferred_auto_commit = auto_commit_owed;\n    }\n',
    '#if defined (SERVER_MODE)\n  if (!final)\n    {\n      tla_trace ("O_UploadOpen sid=%u uow=%d ac=%d", (unsigned) as_info->session_id, ends_unit_of_work ? 1 : 0, auto_commit ? 1 : 0);\n    }\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '      ux_stream_settle_given_up (stream_Deferred_auto_commit, req_info);\n      stream_Deferred_auto_commit = false;\n',
    '#if defined (SERVER_MODE)\n      tla_trace ("O_UploadEnd sid=%u ok=0", (unsigned) as_info->session_id);\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '  err_code = stream_from_end (&count, data, data_len);\n',
    '#if defined (SERVER_MODE)\n  tla_trace ("O_UploadEnd sid=%u ok=%d", (unsigned) as_info->session_id, err_code == NO_ERROR ? 1 : 0);\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '  err_code = stream_from_abort ();\n',
    '#if defined (SERVER_MODE)\n  tla_trace ("O_UploadEnd sid=%u ok=0", (unsigned) as_info->session_id);\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '  err_code = stream_from_read_open (stream_kind, config, config_len, first_max, ux_stream_server_read_flags (flags),\n\t\t\t\t    &handle, buffer, &nread, &reply_flags);\n',
    '#if defined (SERVER_MODE)\n  if (err_code == NO_ERROR && handle != 0)\n    {\n      tla_trace ("O_DownloadOpen sid=%u h=%lld", (unsigned) as_info->session_id, (long long) handle);\n    }\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '  err_code = stream_from_read (handle, buffer, max, ux_stream_server_read_flags (flags), &nread, &reply_flags);\n',
    '#if defined (SERVER_MODE)\n  tla_trace ("O_DownloadOp sid=%u h=%lld ac=%d rel=%d rc=%d", (unsigned) as_info->session_id, (long long) handle, auto_commit ? 1 : 0, (reply_flags & STREAM_FLAG_RELEASED) ? 1 : 0, err_code);\n#endif\n',
)
insert_after(
    "src/broker/cas_execute.c",
    '      err_code = stream_from_release (handle);\n',
    '#if defined (SERVER_MODE)\n      tla_trace ("O_DownloadOp sid=%u h=%lld ac=%d rel=1 rc=%d", (unsigned) as_info->session_id, (long long) handle, auto_commit ? 1 : 0, err_code);\n#endif\n',
)

# 8. src/communication/network_interface_sr.cpp: B_Body
insert_after(
    "src/communication/network_interface_sr.cpp",
    '#include "stream_session.hpp"\n',
    '#include "tla_trace.h"\n',
)
insert_before(
    "src/communication/network_interface_sr.cpp",
    'end:\n  /* before returning or replying: the next request or error rollback must find the slot free */\n  session_unuse_stream_session (thread_p, held);\n',
    '  tla_trace ("B_Body sid=%u op=init rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)
insert_before(
    "src/communication/network_interface_sr.cpp",
    '  if (session != NULL)\n    {\n      error_code = stream_receive (thread_p, held, session, data, data_len);\n    }\n\n  /* before returning or replying: the next request or error rollback must find the slot free */\n  session_unuse_stream_session (thread_p, held);\n  return error_code;\n',
    '',
)
insert_after(
    "src/communication/network_interface_sr.cpp",
    '  if (session != NULL)\n    {\n      error_code = stream_receive (thread_p, held, session, data, data_len);\n    }\n',
    '  tla_trace ("B_Body sid=%u op=send rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)
insert_after(
    "src/communication/network_interface_sr.cpp",
    '      if (error_code == NO_ERROR)\n\t{\n\t  error_code = stream_finish (thread_p, held, session, count);\n\t}\n    }\n',
    '  tla_trace ("B_Body sid=%u op=end rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)
insert_after(
    "src/communication/network_interface_sr.cpp",
    '      (void) logtb_is_interrupted (thread_p, true, &continue_checking);\n      stream_drop_session (thread_p, held, session, true);\n    }\n',
    '  tla_trace ("B_Body sid=%u op=abort rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)
insert_after(
    "src/communication/network_interface_sr.cpp",
    '      error_code = stream_download_open (thread_p, *handles, stream_kind, config, config_len,\n\t\t\t\t\t LOG_FIND_THREAD_TRAN_INDEX (thread_p), logtb_find_current_tranid (thread_p),\n\t\t\t\t\t session_stream_client_id (thread_p), first_max, flags, buf, nread, reply_flags,\n\t\t\t\t\t handle);\n    }\n',
    '  tla_trace ("B_Body sid=%u op=dl_open rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)
insert_after(
    "src/communication/network_interface_sr.cpp",
    '  if (error_code == NO_ERROR)\n    {\n      error_code = stream_download_read (thread_p, *handles, handle, LOG_FIND_THREAD_TRAN_INDEX (thread_p),\n\t\t\t\t\t logtb_find_current_tranid (thread_p), max, flags, buf, nread, reply_flags);\n    }\n',
    '  tla_trace ("B_Body sid=%u op=dl_read rc=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), error_code);\n',
)

# 9. src/communication/network_interface_cl.c: B_EnterSrv / B_ExitSrv / B_ClPost
insert_after(
    "src/communication/network_interface_cl.c",
    '#include "client_session_context.hpp"\n',
    '#include "tla_trace.h"\n',
)
# init
insert_before(
    "src/communication/network_interface_cl.c",
    '      rc = xstream_from_init (thread_p, stream_kind, flags, config, config_len, data, data_len, &final_count, &ends);\n',
    '      tla_trace ("B_EnterSrv sid=%u op=init ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (modification_is_refused (thread_p))\n    {\n      rc = ER_DB_NO_MODIFICATIONS;\n    }\n  else\n    {\n      tla_trace ("B_EnterSrv sid=%u op=init ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n      rc = xstream_from_init (thread_p, stream_kind, flags, config, config_len, data, data_len, &final_count, &ends);\n    }\n\n  exit_server (*thread_p);\n',
    '  if (rc == ER_DB_NO_MODIFICATIONS) tla_trace ("B_EnterSrv sid=%u op=init ro=1 mod=0", (unsigned) db_get_session_id ());\n  tla_trace ("B_ExitSrv sid=%u op=init rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (ends_unit_of_work != NULL)\n    {\n      *ends_unit_of_work = ends;\n    }\n',
    '  tla_trace ("B_ClPost sid=%u op=init rc=%d cl_up=%d cl_dl=%d final=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0, (flags & STREAM_FLAG_FINAL) ? 1 : 0);\n',
)
# send_data
insert_before(
    "src/communication/network_interface_cl.c",
    '      rc = xstream_send_data (thread_p, data, data_len);\n',
    '      tla_trace ("B_EnterSrv sid=%u op=send ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (modification_is_refused (thread_p))\n    {\n      rc = ER_DB_NO_MODIFICATIONS;\n    }\n  else\n    {\n      tla_trace ("B_EnterSrv sid=%u op=send ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n      rc = xstream_send_data (thread_p, data, data_len);\n    }\n\n  exit_server (*thread_p);\n',
    '  if (rc == ER_DB_NO_MODIFICATIONS) tla_trace ("B_EnterSrv sid=%u op=send ro=1 mod=0", (unsigned) db_get_session_id ());\n  tla_trace ("B_ExitSrv sid=%u op=send rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '      stream_Is_open = false;\n      stream_roll_back_given_up (rc != ER_LK_UNILATERALLY_ABORTED && rc != ER_DB_NO_MODIFICATIONS);\n    }\n',
    '  tla_trace ("B_ClPost sid=%u op=send rc=%d cl_up=%d cl_dl=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0);\n',
)
# end
insert_before(
    "src/communication/network_interface_cl.c",
    '      rc = xstream_end (thread_p, data, data_len, count);\n',
    '      tla_trace ("B_EnterSrv sid=%u op=end ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (modification_is_refused (thread_p))\n    {\n      rc = ER_DB_NO_MODIFICATIONS;\n    }\n  else\n    {\n      tla_trace ("B_EnterSrv sid=%u op=end ro=0 mod=1", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0));\n      rc = xstream_end (thread_p, data, data_len, count);\n    }\n\n  exit_server (*thread_p);\n',
    '  if (rc == ER_DB_NO_MODIFICATIONS) tla_trace ("B_EnterSrv sid=%u op=end ro=1 mod=0", (unsigned) db_get_session_id ());\n  tla_trace ("B_ExitSrv sid=%u op=end rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (rc != NO_ERROR)\n    {\n      stream_roll_back_given_up (rc != ER_LK_UNILATERALLY_ABORTED && rc != ER_DB_NO_MODIFICATIONS);\n    }\n  stream_Savepoint = NULL;\n',
    '  tla_trace ("B_ClPost sid=%u op=end rc=%d cl_up=%d cl_dl=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0);\n',
)
# abort
insert_before(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_abort (thread_p);\n',
    '  tla_trace ("B_EnterSrv sid=%u op=abort ro=0 mod=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), logtb_is_tran_modification_disabled (thread_p) ? 0 : 1);\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_abort (thread_p);\n\n  exit_server (*thread_p);\n',
    '  tla_trace ("B_ExitSrv sid=%u op=abort rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  rc = stream_fold_error (rc);\n  stream_roll_back_given_up (rc != ER_LK_UNILATERALLY_ABORTED && rc != ER_DB_NO_MODIFICATIONS);\n',
    '  tla_trace ("B_ClPost sid=%u op=abort rc=%d cl_up=%d cl_dl=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0);\n',
)
# read_open
insert_before(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_read_open (thread_p, stream_kind, config, config_len, first_max, flags, buf, &reply_nread, reply_flags,\n\t\t\t  handle);\n',
    '  tla_trace ("B_EnterSrv sid=%u op=dl_open ro=0 mod=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), logtb_is_tran_modification_disabled (thread_p) ? 0 : 1);\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_read_open (thread_p, stream_kind, config, config_len, first_max, flags, buf, &reply_nread, reply_flags,\n\t\t\t  handle);\n\n  exit_server (*thread_p);\n',
    '  tla_trace ("B_ExitSrv sid=%u op=dl_open rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '\t  (void) stream_from_release (*handle);\n\t  *handle = 0;\n\t  *nread = 0;\n\t}\n    }\n',
    '  tla_trace ("B_ClPost sid=%u op=dl_open rc=%d cl_up=%d cl_dl=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0);\n',
)
# read
insert_before(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_read (thread_p, handle, max, flags, buf, &reply_nread, reply_flags);\n',
    '  tla_trace ("B_EnterSrv sid=%u op=dl_read ro=0 mod=%d", (unsigned) (thread_p->conn_entry != NULL ? thread_p->conn_entry->session_id : 0), logtb_is_tran_modification_disabled (thread_p) ? 0 : 1);\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  rc = xstream_read (thread_p, handle, max, flags, buf, &reply_nread, reply_flags);\n\n  exit_server (*thread_p);\n',
    '  tla_trace ("B_ExitSrv sid=%u op=dl_read rc=%d er=%d", (unsigned) db_get_session_id (), rc, er_errid ());\n',
)
insert_after(
    "src/communication/network_interface_cl.c",
    '  if (*reply_flags & STREAM_FLAG_RELEASED)\n    {\n      stream_download_remove (handle);\n    }\n  if (rc == NO_ERROR)\n    {\n      *nread = reply_nread;\n    }\n',
    '  tla_trace ("B_ClPost sid=%u op=dl_read rc=%d cl_up=%d cl_dl=%d", (unsigned) db_get_session_id (), rc, stream_Is_open ? 1 : 0, stream_Download_count > 0 ? 1 : 0);\n',
)

print("instrumented OK")
