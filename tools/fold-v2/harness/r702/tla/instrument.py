#!/usr/bin/env python3
# instrument.py <worktree>: TLATRACE instrumentation of a log receiver's stop for the trace validation of
# docs/tla/CBRD-27430-U3 RecvStop (workspace #702; cubrid-tla TRACE.md). Applied to a worktree as an uncommitted
# diff and taken out again with `git checkout`; it only adds lines. Events go to
# $CUBRID_TLATRACE/tlatrace.<pid>.log, seq = CLOCK_MONOTONIC ns taken inside the step (after u3/tla/instrument.py).
import sys
W = sys.argv[1].rstrip('/') + '/'


def patch(path, pairs):
    s = open(W + path).read()
    for a, b in pairs:
        assert s.count(a) == 1, (path, a[:70], s.count(a))
        s = s.replace(a, b)
    open(W + path, 'w').write(s)


open(W + 'src/base/tlatrace.h', 'w').write(r'''#ifndef _TLATRACE_H_
#define _TLATRACE_H_
/* evidence tooling of a scratch worktree: one line per step of the TLA+ refinement map */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static inline unsigned long long
tlatrace_seq (void)
{
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  return (unsigned long long) ts.tv_sec * 1000000000ULL + (unsigned long long) ts.tv_nsec;
}

static inline void
tlatrace (unsigned long long seq, const char *fmt, ...)
{
  const char *dir = getenv ("CUBRID_TLATRACE");
  char path[1024], line[1024];
  FILE *fp;
  va_list ap;
  int n;

  if (dir == NULL || dir[0] == '\0')
    {
      return;
    }
  n = snprintf (line, sizeof (line), "TLATRACE seq=%llu ", seq);
  va_start (ap, fmt);
  vsnprintf (line + n, sizeof (line) - n, fmt, ap);
  va_end (ap);
  snprintf (path, sizeof (path), "%s/tlatrace.%d.log", dir, (int) getpid ());
  fp = fopen (path, "a");
  if (fp != NULL)
    {
      fprintf (fp, "%s\n", line);
      fclose (fp);
    }
}
#endif /* _TLATRACE_H_ */
''')

# StopRequest: the flag and the shutdown, inside the group's mutex; only a receiver that has its socket
patch('src/connection/server_support.c', [
    ('#include "server_support.h"\n', '#include "server_support.h"\n#include "tlatrace.h"\n'),
    ('''  pthread_mutex_lock (&group->mutex);
  group->stop = true;
  pthread_cond_broadcast (&group->cond);
''', '''  pthread_mutex_lock (&group->mutex);
  if (group->type == HB_PTYPE_COPYLOGDB && !group->stop && group->peer_fd >= 0)
    {
      tlatrace (tlatrace_seq (), "a=StopRequest p=master");
    }
  group->stop = true;
  pthread_cond_broadcast (&group->cond);
'''),
])

patch('src/transaction/log_writer.c', [
    ('#include "server_support.h"\n', '''#include "server_support.h"
#include "tlatrace.h"
/* the receiver of this thread: 0 not connected, 1 connected (RecvStarts logged), 2 its end is logged */
static thread_local int tla_recv = 0;
'''),
    # RecvWrites: the header is on the disk
    ('''  /* save last checkpoint pageid */
  logwr_Gl.last_chkpt_pageid = logwr_Gl.hdr.chkpt_lsa.pageid;
''', '''#if defined(SERVER_MODE)
  if (tla_recv == 1 && logwr_Gl.hdr.ha_server_state != HA_SERVER_STATE_DEAD)
    {
      tlatrace (tlatrace_seq (), "a=RecvWrites p=recv");
    }
#endif /* SERVER_MODE */
  /* save last checkpoint pageid */
  logwr_Gl.last_chkpt_pageid = logwr_Gl.hdr.chkpt_lsa.pageid;
'''),
    # RecvClassifies under a stop request
    ('''  if (logwr_need_shutdown)
    {
      return NO_ERROR;
    }
  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_NET_SERVER_CRASHED, 0);
''', '''  if (logwr_need_shutdown)
    {
      if (tla_recv == 1)
	{
	  tla_recv = 2;
	  tlatrace (tlatrace_seq (), "a=RecvClassifies p=recv dead=0");
	}
      return NO_ERROR;
    }
  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_NET_SERVER_CRASHED, 0);
'''),
    # RecvStarts: the connect went through
    ('''      ctx_ptr->rc = logwr_Peer_fd;
''', '''      ctx_ptr->rc = logwr_Peer_fd;
      tla_recv = 1;
      tlatrace (tlatrace_seq (), "a=RecvStarts p=recv");
'''),
    # RecvClassifies: the peer's server is dead, after the header is written
    ('''      logwr_Gl.hdr.ha_server_state = HA_SERVER_STATE_DEAD;
      logwr_flush_header_page ();
      ctx_ptr->shutdown = true;
''', '''      logwr_Gl.hdr.ha_server_state = HA_SERVER_STATE_DEAD;
      logwr_flush_header_page ();
      if (tla_recv == 1)
	{
	  tla_recv = 2;
	  tlatrace (tlatrace_seq (), "a=RecvClassifies p=recv dead=1");
	}
      ctx_ptr->shutdown = true;
'''),
    # RecvSeesStop: the loop read the flag between two exchanges
    ('''      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_HA_LW_STOPPED_BY_SIGNAL, 0);
      error = ER_HA_LW_STOPPED_BY_SIGNAL;
''', '''      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_HA_LW_STOPPED_BY_SIGNAL, 0);
      error = ER_HA_LW_STOPPED_BY_SIGNAL;
#if defined(SERVER_MODE)
      if (tla_recv == 1)
	{
	  tla_recv = 2;
	  tlatrace (tlatrace_seq (), "a=RecvSeesStop p=recv");
	}
#endif /* SERVER_MODE */
'''),
    # RecvErrors: any other end of a connected receiver
    ('''#if defined(SERVER_MODE)
  logwr_peer_close ();
#endif /* SERVER_MODE */
''', '''#if defined(SERVER_MODE)
  if (tla_recv == 1)
    {
      tlatrace (tlatrace_seq (), "a=RecvErrors p=recv err=%d", error);
    }
  tla_recv = 0;
  logwr_peer_close ();
#endif /* SERVER_MODE */
'''),
])

# ApplierSeesDead, ApplierWakes: the 60 seconds after the owner record is cleared on a dead source
patch('src/transaction/log_applier.c', [
    ('#include "server_support.h"\n', '#include "server_support.h"\n#include "tlatrace.h"\n'),
    ('''  if (clear_owner)
    {
      LA_SLEEP (60, 0);
    }
''', '''  if (clear_owner)
    {
#if defined (SERVER_MODE)
      bool tla_dead = (la_Info.act_log.log_hdr != NULL
		       && la_Info.act_log.log_hdr->ha_server_state == HA_SERVER_STATE_DEAD);
      if (tla_dead)
	{
	  tlatrace (tlatrace_seq (), "a=ApplierSeesDead p=appl");
	}
#endif /* SERVER_MODE */
      LA_SLEEP (60, 0);
#if defined (SERVER_MODE)
      if (tla_dead)
	{
	  tlatrace (tlatrace_seq (), "a=ApplierWakes p=appl");
	}
#endif /* SERVER_MODE */
    }
'''),
])
print('instrumented', W)
