# TLATRACE events for CdcSessionTrace (docs/tla/CBRD-27430-cdc), into a scratch worktree (adds lines only).
# usage: instrument.py <worktree>
import sys
W = sys.argv[1]

def edit(path, steps):
    p = W + '/' + path
    s = open(p).read()
    for kind, anchor, text, cnt in steps:
        assert s.count(anchor) == cnt, (path, anchor[:70], s.count(anchor))
        s = s.replace(anchor, anchor + text if kind == 'after' else text + anchor)
    open(p, 'w').write(s)

# the writer: one file per server process; seq taken under the file mutex, which every event takes inside its step
edit('src/transaction/log_manager.h', [
    ('before', 'extern LOG_EXTRACT_OWNER cdc_Session_owner;\n',
     'extern thread_local const char *tla719_point;\nextern thread_local bool tla719_opened;\n'
     'extern void tla719 (const char *fmt, ...);\n', 1),
])
edit('src/transaction/log_manager.c', [
    ('after', 'LOG_EXTRACT_OWNER cdc_Session_owner = LOG_EXTRACT_OWNER_INITIALIZER;\n', '''
thread_local const char *tla719_point = NULL;
thread_local bool tla719_opened = false;
static pthread_mutex_t tla719_mutex = PTHREAD_MUTEX_INITIALIZER;
static FILE *tla719_file = NULL;
static unsigned long tla719_seq = 0;
void
tla719 (const char *fmt, ...)
{
  const char *path = getenv ("CUBRID_TLA_TRACE");
  char name[PATH_MAX];
  va_list ap;
  if (path == NULL)
    {
      return;
    }
  pthread_mutex_lock (&tla719_mutex);
  if (tla719_file == NULL)
    {
      snprintf (name, sizeof (name), "%s.%d", path, (int) getpid ());
      tla719_file = fopen (name, "a");
    }
  if (tla719_file != NULL)
    {
      fprintf (tla719_file, "TLATRACE seq=%lu ", ++tla719_seq);
      va_start (ap, fmt);
      vfprintf (tla719_file, fmt, ap);
      va_end (ap);
      fprintf (tla719_file, "\\n");
      fflush (tla719_file);
    }
  pthread_mutex_unlock (&tla719_mutex);
}
''', 1),
    # Claim: inside the owner lock, after the owner is set
    ('before', '''  r = rmutex_unlock (NULL, &thread_p->conn_entry->rmutex);
  assert (r == NO_ERROR);

  pthread_mutex_unlock (&owner->lock);
  return true;''', '''  if (owner == &cdc_Session_owner)
    {
      tla719 ("p=c%d a=Claim prev=c%d", thread_p->conn_entry->client_id,
	      prev_client_id != NULL ? *prev_client_id : -2);
    }
''', 1),
    # Admit / Reply / StartReply / EndReq: the owner check, inside the owner lock
    ('after', '''  pthread_mutex_lock (&owner->lock);
  is_owner = log_extract_owner_is_owner_locked (owner, thread_p);
''', '''#if defined (SERVER_MODE)
  if (owner == &cdc_Session_owner && tla719_point != NULL)
    {
      tla719 ("p=c%d a=%s own=%d", thread_p->conn_entry->client_id, tla719_point, is_owner ? 1 : 0);
      tla719_point = NULL;
    }
#endif
''', 1),
])
edit('src/communication/network_interface_sr.cpp', [
    ('before', '''  if (!log_extract_owner_is_owner (&cdc_Session_owner, thread_p))
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_AU_DBA_ONLY, 1, "cdc");
      error_code = ER_AU_DBA_ONLY;
      goto error;
    }''', '  tla719_point = "Admit";\n', 2),
    ('before', '''  if (!log_extract_owner_is_owner (&cdc_Session_owner, thread_p))
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_AU_DBA_ONLY, 1, "cdc");
      return ER_AU_DBA_ONLY;
    }''', '  tla719_point = "Admit";\n', 1),
    ('before', '''  if (!log_extract_owner_is_owner (&cdc_Session_owner, thread_p))
    {
      er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_AU_DBA_ONLY, 1, "cdc");
      error_code = ER_AU_DBA_ONLY;
    }''', '  tla719_point = "EndReq";\n', 1),
])
edit('src/communication/network_interface_cl.c', [
    ('after', '''  const bool dba_group = request != NET_SERVER_CDC_START_SESSION || au_is_dba_group_member (Au_user);
''', '''  tla719 ("p=c%d a=Send k=%s", thread_get_thread_entry_info ()->conn_entry->client_id,
	  request == NET_SERVER_CDC_START_SESSION ? "start" : request == NET_SERVER_CDC_END_SESSION ? "end" : "op");
''', 1),
    ('after', '''	  /* develop's API refused a user outside the DBA group at its own login */
''', '''	  tla719 ("p=c%d a=Claim refused=1", thread_p->conn_entry->client_id);
''', 1),
    ('before', '''      *owner_lost = error == NO_ERROR && !log_extract_owner_is_owner (&cdc_Session_owner, thread_p);''',
     '      tla719_point = "StartReply";\n', 1),
    ('before', '''      *owner_lost = error == ER_AU_DBA_ONLY || !log_extract_owner_is_owner (&cdc_Session_owner, thread_p);''',
     '      tla719_point = "Reply";\n', 3),
    ('after', '''      *owner_lost = error == ER_AU_DBA_ONLY || !log_extract_owner_is_owner (&cdc_Session_owner, thread_p);''',
     '\n      tla719_point = NULL;', 3),
])
edit('src/connection/driver_session.cpp', [
    ('after', '''	  css_decrement_num_conn_fold (conn->client_type, conn->fold_seat);
	  conn->fold_seat = CSS_FOLD_SEAT_NONE;
''', '''	  tla719 ("p=c%d a=Open slot=k%d dba=%d", conn->client_id, tm_Tran_index, au_is_dba_group_member (Au_user) ? 1 : 0);
	  tla719_opened = true;
''', 1),
    # Gone: the session ends, before its transaction index is given back (a later session may take it)
    ('before', '''	  (void) boot_unregister_client (tm_Tran_index);''', '''	  if (tla719_opened)
	    {
	      tla719 ("p=c%d a=Gone", conn->client_id);
	      tla719_opened = false;
	    }
''', 2),
])
print('instrumented')
