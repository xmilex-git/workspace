#!/usr/bin/env python3
# instrument.py <worktree>: TLATRACE instrumentation of the U3 control plane for trace validation (cubrid-tla
# TRACE.md). Applied to a scratch worktree of the exact engine sha, never committed. It only adds lines.
# Events go to $CUBRID_TLATRACE/tlatrace.<pid>.log, seq = CLOCK_MONOTONIC ns taken inside the step (cub_master
# and cub_server are two processes of one host: one clock orders them).
import sys, os
W=sys.argv[1].rstrip('/')+'/'
def patch(path, pairs):
    s=open(W+path).read()
    for a,b in pairs:
        assert s.count(a)==1,(path,a[:70],s.count(a))
        s=s.replace(a,b)
    open(W+path,'w').write(s)

open(W+'src/base/tlatrace.h','w').write(r'''#ifndef _TLATRACE_H_
#define _TLATRACE_H_
/* evidence tooling of a scratch worktree: one line per step of the TLA+ refinement map */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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

/* "<utility>_<base name of the -L path>" of a group's args */
static inline const char *
tlatrace_group (const char *args, char *out, size_t size)
{
  char buf[4096];
  char *tok, *save;
  const char *util = "none", *path = "none", *base;
  int i;

  strncpy (buf, args, sizeof (buf) - 1);
  buf[sizeof (buf) - 1] = '\0';
  for (i = 0, tok = strtok_r (buf, " \t\n", &save); tok != NULL; i++, tok = strtok_r (NULL, " \t\n", &save))
    {
      if (i == 1)
	{
	  util = tok;
	}
      else if (strcmp (tok, "-L") == 0)
	{
	  tok = strtok_r (NULL, " \t\n", &save);
	  if (tok == NULL)
	    {
	      break;
	    }
	  path = tok;
	}
    }
  base = strrchr (path, '/');
  base = (base != NULL) ? base + 1 : path;
  snprintf (out, size, "%s_%s", util, base);
  return out;
}

static inline const char *
tlatrace_base (const char *path)
{
  const char *base = strrchr (path, '/');
  return (base != NULL) ? base + 1 : path;
}
#endif /* _TLATRACE_H_ */
''')

# ---- cub_master
patch('src/executables/master_heartbeat.c', [
('#include "heartbeat.h"\n', '#include "heartbeat.h"\n#include "tlatrace.h"\n'),
# UserStart
('''  proc = (server != NULL) ? hb_alloc_new_proc () : NULL;
  if (proc == NULL || !hb_group_send (server, SERVER_START_HA_GROUP, args))''',
 '''  proc = (server != NULL) ? hb_alloc_new_proc () : NULL;
  unsigned long long tla_seq = tlatrace_seq ();
  char tla_g[512];
  if (proc == NULL || !hb_group_send (server, SERVER_START_HA_GROUP, args))'''),
('''  proc->type = type;
  proc->pid = server->pid;
  proc->state = HB_PSTATE_STARTED;
  proc->sfd = INVALID_SOCKET;''',
 '''  tlatrace (tla_seq, "a=UserStart p=master g=%s", tlatrace_group (args, tla_g, sizeof (tla_g)));
  proc->type = type;
  proc->pid = server->pid;
  proc->state = HB_PSTATE_STARTED;
  proc->sfd = INVALID_SOCKET;'''),
# Restart
('''      if (server == NULL || !hb_group_send (server, SERVER_START_HA_GROUP, proc->args))
	{
	  pthread_mutex_unlock (&hb_Resource->lock);
	  error = hb_resource_job_queue (HB_RJOB_PROC_START, arg, HB_JOB_TIMER_WAIT_A_SECOND);''',
 '''      unsigned long long tla_seq = tlatrace_seq ();
      char tla_g[512];
      if (server == NULL || !hb_group_send (server, SERVER_START_HA_GROUP, proc->args))
	{
	  pthread_mutex_unlock (&hb_Resource->lock);
	  error = hb_resource_job_queue (HB_RJOB_PROC_START, arg, HB_JOB_TIMER_WAIT_A_SECOND);'''),
('''      proc->pid = server->pid;
      proc->state = HB_PSTATE_STARTED;
      gettimeofday (&proc->stime, NULL);
      pthread_mutex_unlock (&hb_Resource->lock);
      free_and_init (arg);
      return;''',
 '''      tlatrace (tla_seq, "a=Restart p=master g=%s", tlatrace_group (proc->args, tla_g, sizeof (tla_g)));
      proc->pid = server->pid;
      proc->state = HB_PSTATE_STARTED;
      gettimeofday (&proc->stime, NULL);
      pthread_mutex_unlock (&hb_Resource->lock);
      free_and_init (arg);
      return;'''),
# UserStop of a dead entry
('''      /* an HA thread group that ended and is not started again yet: there is nothing to stop */
      hb_Resource->num_procs--;''',
 '''      /* an HA thread group that ended and is not started again yet: there is nothing to stop */
      char tla_g[512];
      tlatrace (tlatrace_seq (), "a=UserStop p=master g=%s k=dead", tlatrace_group (proc->args, tla_g, sizeof (tla_g)));
      hb_Resource->num_procs--;'''),
# UserStop of a live entry
('''      if (hb_group_parse (proc->args, db_name, sizeof (db_name), name, sizeof (name)) != HB_PTYPE_MAX)
	{
	  server = hb_return_server_proc (db_name, false);
	}''',
 '''      char tla_g[512];
      tlatrace (tlatrace_seq (), "a=UserStop p=master g=%s k=live", tlatrace_group (proc->args, tla_g, sizeof (tla_g)));
      if (hb_group_parse (proc->args, db_name, sizeof (db_name), name, sizeof (name)) != HB_PTYPE_MAX)
	{
	  server = hb_return_server_proc (db_name, false);
	}'''),
# MasterRecv
('''  (void) pthread_mutex_lock (&hb_Resource->lock);
  proc = hb_return_proc_by_args (notice.args);
  if (proc == NULL || !HB_PROC_IS_GROUP (proc))''',
 '''  (void) pthread_mutex_lock (&hb_Resource->lock);
  {
    char tla_g[512];
    tlatrace (tlatrace_seq (), "a=MasterRecv p=master g=%s t=%s", tlatrace_group (notice.args, tla_g, sizeof (tla_g)),
	      kind == HB_GROUP_STARTED ? "started" : kind == HB_GROUP_ENDED_FOR_GOOD ? "quit" : "ended");
  }
  proc = hb_return_proc_by_args (notice.args);
  if (proc == NULL || !HB_PROC_IS_GROUP (proc))'''),
# MasterSeesServerGone
('''  if (proc->type == HB_PTYPE_SERVER)
    {
      hb_group_server_gone (proc);
    }''',
 '''  if (proc->type == HB_PTYPE_SERVER)
    {
      tlatrace (tlatrace_seq (), "a=MasterSeesServerGone p=master");
      hb_group_server_gone (proc);
    }'''),
# MasterEscalate
('''	      /* for an HA thread group that does not end this is its server: the group's threads cannot be ended
	       * alone, and the server's restart gives back a state cub_master can start the group in */
	      kill (proc->pid, SIGKILL);''',
 '''	      /* for an HA thread group that does not end this is its server: the group's threads cannot be ended
	       * alone, and the server's restart gives back a state cub_master can start the group in */
	      if (HB_PROC_IS_GROUP (proc))
		{
		  char tla_g[512];
		  tlatrace (tlatrace_seq (), "a=MasterEscalate p=master g=%s",
			    tlatrace_group (proc->args, tla_g, sizeof (tla_g)));
		}
	      kill (proc->pid, SIGKILL);'''),
])

# ---- the server's group table and applier state table
patch('src/connection/server_support.c', [
('#include "server_support.h"\n', '#include "server_support.h"\n#include "tlatrace.h"\n'),
('''  pthread_mutex_lock (&css_Ha_group_mutex);
  for (g = css_Ha_groups; g != NULL && group != NULL; g = g->next)''',
 '''  pthread_mutex_lock (&css_Ha_group_mutex);
  unsigned long long tla_seq = tlatrace_seq ();
  for (g = css_Ha_groups; g != NULL && group != NULL; g = g->next)'''),
('''  if (!css_Ha_groups_stopping)
    {
      cubconn::master::post_ha_group_notice (started ? HB_GROUP_STARTED : HB_GROUP_ENDED, args);
    }''',
 '''  {
    char tla_g[512];
    tlatrace (tla_seq, "a=ServerRecv p=server g=%s t=start r=%s", tlatrace_group (args, tla_g, sizeof (tla_g)),
	      started ? "started" : css_Ha_groups_stopping ? "ignored" : "refused");
  }
  if (!css_Ha_groups_stopping)
    {
      cubconn::master::post_ha_group_notice (started ? HB_GROUP_STARTED : HB_GROUP_ENDED, args);
    }'''),
('''  pthread_mutex_lock (&css_Ha_group_mutex);
  for (g = css_Ha_groups; g != NULL; g = g->next)
    {
      if (strcmp (g->args, args) == 0)''',
 '''  pthread_mutex_lock (&css_Ha_group_mutex);
  {
    char tla_g[512];
    tlatrace (tlatrace_seq (), "a=ServerRecv p=server g=%s t=stop", tlatrace_group (args, tla_g, sizeof (tla_g)));
  }
  for (g = css_Ha_groups; g != NULL; g = g->next)
    {
      if (strcmp (g->args, args) == 0)'''),
('''  *p = group->next;
  if (!css_Ha_groups_stopping)''',
 '''  *p = group->next;
  {
    char tla_g[512];
    tlatrace (tlatrace_seq (), "a=GroupEnd p=server g=%s t=%s", tlatrace_group (group->args, tla_g, sizeof (tla_g)),
	      css_Ha_groups_stopping ? "silent" : group->no_restart ? "quit" : "ended");
  }
  if (!css_Ha_groups_stopping)'''),
('''  pthread_mutex_lock (&css_Ha_group_mutex);
  css_Ha_groups_stopping = true;''',
 '''  pthread_mutex_lock (&css_Ha_group_mutex);
  tlatrace (tlatrace_seq (), "a=ServerShutdown p=server");
  css_Ha_groups_stopping = true;'''),
# the applier state table
('''	  if (table->state == state)
	    {
	      csect_exit (thread_p, CSECT_HA_SERVER_STATE);
	      return NO_ERROR;
	    }''',
 '''	  if (table->state == state)
	    {
	      if (css_Ha_group != NULL)
		{
		  tlatrace (tlatrace_seq (), "a=NotifySame p=%s s=%s", tlatrace_base (css_Ha_group->log_path),
			    css_ha_applier_state_string (state));
		}
	      csect_exit (thread_p, CSECT_HA_SERVER_STATE);
	      return NO_ERROR;
	    }'''),
('''  csect_exit (thread_p, CSECT_HA_SERVER_STATE);
  cubconn::adoption::admission_changed ();
  return NO_ERROR;
}''',
 '''  if (css_Ha_group != NULL)
    {
      tlatrace (tlatrace_seq (), "a=Notify p=%s s=%s srv=%s", tlatrace_base (css_Ha_group->log_path),
		css_ha_applier_state_string (state), css_ha_server_state_string (ha_Server_state));
    }
  csect_exit (thread_p, CSECT_HA_SERVER_STATE);
  cubconn::adoption::admission_changed ();
  return NO_ERROR;
}'''),
('''  csect_enter (thread_p, CSECT_HA_SERVER_STATE, INF_WAIT);

  orig_state = ha_Server_state;
''',
 '''  csect_enter (thread_p, CSECT_HA_SERVER_STATE, INF_WAIT);

  orig_state = ha_Server_state;
  const HA_SERVER_STATE tla_req_state = state;
'''),
('''  csect_exit (thread_p, CSECT_HA_SERVER_STATE);
  /* outside the critical section: a broker that does not read its channel must not hold the state change */''',
 '''  tlatrace (tlatrace_seq (), "a=ChangeState p=server from=%s req=%s srv=%s", css_ha_server_state_string (orig_state),
	    css_ha_server_state_string (tla_req_state), css_ha_server_state_string (ha_Server_state));
  csect_exit (thread_p, CSECT_HA_SERVER_STATE);
  /* outside the critical section: a broker that does not read its channel must not hold the state change */'''),
])

# ---- the server's master connector
patch('src/connection/master_connector.cpp', [
('#include "master_connector.hpp"\n', '#include "master_connector.hpp"\n#include "tlatrace.h"\n'),
('''      notice = ha_notices.front ();
      ha_notices.pop_front ();''',
 '''      notice = ha_notices.front ();
      ha_notices.pop_front ();
      {
	char tla_g[512];
	const int tla_kind = ntohl (notice.started);
	tlatrace (tlatrace_seq (), "a=QSend p=server g=%s t=%s", tlatrace_group (notice.args, tla_g, sizeof (tla_g)),
		  tla_kind == HB_GROUP_STARTED ? "started" : tla_kind == HB_GROUP_ENDED_FOR_GOOD ? "quit" : "ended");
      }'''),
('''	/* register myself to master */
	if (!HA_DISABLED ())
	  {
	    if (!this->prepare_heartbeat_register (ctx))''',
 '''	/* register myself to master */
	if (!HA_DISABLED ())
	  {
	    tlatrace (tlatrace_seq (), "a=ServerRegister p=server");
	    if (!this->prepare_heartbeat_register (ctx))'''),
('''	if (!HA_DISABLED ())
	  {
	    er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_HB_PROCESS_EVENT, 2,
		    "Disconnected with the cub_master and will shut itself down", "");
	    m_stop = true;
	    return true;
	  }''',
 '''	if (!HA_DISABLED ())
	  {
	    tlatrace (tlatrace_seq (), "a=ServerSeesMasterGone p=server");
	    er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_HB_PROCESS_EVENT, 2,
		    "Disconnected with the cub_master and will shut itself down", "");
	    m_stop = true;
	    return true;
	  }'''),
])

# ---- the applier's session, the owner record, the receiver's descriptors
patch('src/executables/util_cs.c', [
('#include "utility.h"\n', '#include "utility.h"\n#include "tlatrace.h"\n'),
('''  /* applylogdb should not fire trigger action */
  db_disable_trigger ();
  /* set lock timeout to infinite */
  db_set_lock_timeout (-1);

  /* a stop request interrupts the session's transaction, which may wait for a lock without a limit */
  css_ha_group_set_tran_index (tm_Tran_index);
  error = la_apply_log_file (a->database_name, a->log_path, a->max_mem_size);''',
 '''  tlatrace (tlatrace_seq (), "a=AppStart p=%s", tlatrace_base (a->log_path));
  /* applylogdb should not fire trigger action */
  db_disable_trigger ();
  /* set lock timeout to infinite */
  db_set_lock_timeout (-1);

  /* a stop request interrupts the session's transaction, which may wait for a lock without a limit */
  css_ha_group_set_tran_index (tm_Tran_index);
  error = la_apply_log_file (a->database_name, a->log_path, a->max_mem_size);
  tlatrace (tlatrace_seq (), "a=AppEnd p=%s", tlatrace_base (a->log_path));'''),
])
patch('src/storage/file_io.c', [
('#include "file_io.h"\n', '#include "file_io.h"\n#include "tlatrace.h"\n'),
# LockEnter / LockCheck / LockWrite
('''  envvar_vardir_file (lock_dir, sizeof (lock_dir), "APPLYLOGDB");
  if (snprintf (lock_path, sizeof (lock_path) - 1, "%s/%s", lock_dir, db_name) < 0)
    {
      assert (false);
      result = FILEIO_NOT_LOCKF;
      goto error_return;
    }
''',
 '''  tlatrace (tlatrace_seq (), "a=LockEnter p=%s", tlatrace_base (log_path));
  envvar_vardir_file (lock_dir, sizeof (lock_dir), "APPLYLOGDB");
  if (snprintf (lock_path, sizeof (lock_path) - 1, "%s/%s", lock_dir, db_name) < 0)
    {
      assert (false);
      result = FILEIO_NOT_LOCKF;
      goto error_return;
    }
'''),
('''	      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_IO_MOUNT_LOCKED, 6, lock_path, db_name, "-", pid, "-", "-");

	      fclose (fp);
''',
 '''	      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_IO_MOUNT_LOCKED, 6, lock_path, db_name, "-", pid, "-", "-");
	      tlatrace (tlatrace_seq (), "a=LockCheck p=%s r=refused", tlatrace_base (log_path));

	      fclose (fp);
'''),
('''  if (fileio_lock_file_write (fd, 0, SEEK_SET, 0) < 0)
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_IO_MOUNT_LOCKED, 6, lock_path, db_name, "-", 0, "-", "-");
''',
 '''  tlatrace (tlatrace_seq (), "a=LockCheck p=%s r=ok", tlatrace_base (log_path));
  if (fileio_lock_file_write (fd, 0, SEEK_SET, 0) < 0)
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_IO_MOUNT_LOCKED, 6, lock_path, db_name, "-", 0, "-", "-");
'''),
('''      fprintf (fp, "%-10d %s %s", pid, db_name, log_path);
      fflush (fp);
      fclose (fp);
''',
 '''      fprintf (fp, "%-10d %s %s", pid, db_name, log_path);
      fflush (fp);
      fclose (fp);
      tlatrace (tlatrace_seq (), "a=LockWrite p=%s", tlatrace_base (log_path));
'''),
# Unlock
('''  if (clear_owner)
    {
      fp = fopen (lock_path, "w+");''',
 '''  tlatrace (tlatrace_seq (), "a=UnlockEnter p=owner clear=%d", clear_owner ? 1 : 0);
  if (clear_owner)
    {
      fp = fopen (lock_path, "w+");'''),
('''      if (end_offset > 0)
	{
	  fprintf (fp, "%*s", (int) end_offset, " ");
	}
      fflush (fp);
      fclose (fp);
    }
''',
 '''      if (end_offset > 0)
	{
	  fprintf (fp, "%*s", (int) end_offset, " ");
	}
      fflush (fp);
      fclose (fp);
      tlatrace (tlatrace_seq (), "a=UnlockClear p=owner");
    }
'''),
('''  if (result == FILEIO_NOT_LOCKF)
    {
      fileio_close ((*lockf_vdes));
      (*lockf_vdes) = NULL_VOLDES;
    }

  return result;
}''',
 '''  if (result == FILEIO_NOT_LOCKF)
    {
      fileio_close ((*lockf_vdes));
      (*lockf_vdes) = NULL_VOLDES;
    }
  tlatrace (tlatrace_seq (), "a=UnlockRelease p=owner clear=%d", clear_owner ? 1 : 0);

  return result;
}'''),
])
patch('src/storage/file_io.c', [
('''#if defined(SERVER_MODE)
  if (fileio_Thread_keeps_own_volumes)
    {
      return vol_fd;
    }
#endif /* SERVER_MODE */
''',
 '''#if defined(SERVER_MODE)
  if (fileio_Thread_keeps_own_volumes)
    {
      tlatrace (tlatrace_seq (), "a=ReceiverOpen p=fd%d vol=%d l=%s", vol_fd, (int) vol_id, vol_label_p);
      /* the lookup the claim is about, made right after the receiver opened a file of the same volume number */
      (void) fileio_get_volume_descriptor (LOG_DBLOG_ACTIVE_VOLID);
      return vol_fd;
    }
#endif /* SERVER_MODE */
'''),
('''  if (fileio_Thread_keeps_own_volumes)
    {
      (void) fileio_synchronize (thread_p, vol_fd, vlabel, true);
    }''',
 '''  if (fileio_Thread_keeps_own_volumes)
    {
      tlatrace (tlatrace_seq (), "a=ReceiverClose p=fd%d", vol_fd);
      (void) fileio_synchronize (thread_p, vol_fd, vlabel, true);
    }'''),
('''      sys_vol_info_p = fileio_find_system_volume (NULL, fileio_is_system_volume_id_equal, &arg);
      if (sys_vol_info_p)
	{
	  vol_fd = sys_vol_info_p->vdes;
	}''',
 '''      sys_vol_info_p = fileio_find_system_volume (NULL, fileio_is_system_volume_id_equal, &arg);
      if (sys_vol_info_p)
	{
	  static std::atomic<int> tla_lookups { 0 };
	  if (vol_id == LOG_DBLOG_ACTIVE_VOLID && tla_lookups.fetch_add (1) < 200)
	    {
	      tlatrace (tlatrace_seq (), "a=ServerLookup p=server l=%s", sys_vol_info_p->vlabel);
	    }
	  vol_fd = sys_vol_info_p->vdes;
	}'''),
])
# ---- fault injection for the recorded runs (flag files in $CUBRID_TLATRACE)
patch('src/transaction/log_applier.c', [
('#include "log_applier.h"\n', '#include "log_applier.h"\n#include "tlatrace.h"\n'),
('''      while (!LSA_ISNULL (&la_Info.final_lsa) && la_applier_need_shutdown == false)
	{
''',
 '''      while (!LSA_ISNULL (&la_Info.final_lsa) && la_applier_need_shutdown == false)
	{
	  if (getenv ("CUBRID_TLATRACE") != NULL)
	    {
	      /* the applier ends in error, as it does on a log page it cannot read */
	      char tla_flag[1024];
	      snprintf (tla_flag, sizeof (tla_flag), "%s/fail_applier", getenv ("CUBRID_TLATRACE"));
	      if (unlink (tla_flag) == 0)
		{
		  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_LOG_PAGE_CORRUPTED, 1, la_Info.final_lsa.pageid);
		  la_shutdown ();
		  return ER_LOG_PAGE_CORRUPTED;
		}
	    }
'''),
])
patch('src/executables/util_cs.c', [
('''  er_set_thread_msglog (NULL);

  return status;
}''',
 '''  if (getenv ("CUBRID_TLATRACE") != NULL)
    {
      /* a group that does not end: its thread stays while the flag file is there */
      char tla_flag[1024];
      snprintf (tla_flag, sizeof (tla_flag), "%s/hang_group", getenv ("CUBRID_TLATRACE"));
      while (access (tla_flag, F_OK) == 0)
	{
	  usleep (200 * 1000);
	}
    }
  er_set_thread_msglog (NULL);

  return status;
}'''),
])
print('instrumented', W)
