import sys, os  # r4: the patch of b0ce08a153 (patch3.py with its anchors moved)
W = sys.argv[1]
def ins(path, anchor, text, after=True, occurrence=1):
    p = os.path.join(W, path)
    s = open(p).read()
    n = s.count(anchor)
    if n < occurrence:
        sys.exit("anchor %d/%d not found in %s: %r" % (occurrence, n, path, anchor[:80]))
    if n != 1 and occurrence == 1 and not anchor.endswith('\x00'):
        sys.exit("anchor not unique (%d) in %s: %r" % (n, path, anchor[:80]))
    idx = -1
    for _ in range(occurrence):
        idx = s.index(anchor, idx + 1)
    if after:
        pos = idx + len(anchor)
        s = s[:pos] + text + s[pos:]
    else:
        s = s[:idx] + text + s[idx:]
    open(p, 'w').write(s)

# ---- helpers: log_impl.h declarations
ins('src/transaction/log_impl.h', 'extern void logtb_find_smallest_lsa (THREAD_ENTRY * thread_p, LOG_LSA * lsa);\n',
'''/* TLA+ trace instrumentation (review scratch) */
extern void tla_trace (const char *fmt, ...);
extern void tla_lock (void);
extern void tla_unlock (void);
extern void tla_tx (int tran_index);
extern void tla_delay (const char *name);
struct tla_unlocker
{
  ~tla_unlocker ()
  {
    tla_unlock ();
  }
};
''')

# ---- helpers: definitions in log_tran_table.c
ins('src/transaction/log_tran_table.c', 'static const unsigned int LOGTB_RETRY_SLAM_MAX_TIMES = 10;\n',
r'''
/* TLA+ trace instrumentation (review scratch) */
#include <mutex>
#include <cstdarg>
static std::recursive_mutex tla_mtx;
static FILE *tla_fp = NULL;
static bool tla_opened = false;
static unsigned long long tla_seq = 0;
void
tla_lock (void)
{
  tla_mtx.lock ();
}
void
tla_unlock (void)
{
  tla_mtx.unlock ();
}
void
tla_trace (const char *fmt, ...)
{
  va_list ap;
  tla_mtx.lock ();
  if (!tla_opened)
    {
      const char *p = getenv ("CUBRID_TLA_TRACE_FILE");
      tla_fp = (p != NULL) ? fopen (p, "a") : NULL;
      tla_opened = true;
      if (tla_fp != NULL)
	{
	  fprintf (tla_fp, "TLATRACE seq=%llu a=Boot nx=%d ld=%d sc=%d\n", ++tla_seq, log_Gl.hdr.nxarv_num,
		   log_Gl.hdr.last_deleted_arv_num, log_Gl.hdr.last_arv_num_for_syscrashes);
	}
    }
  if (tla_fp != NULL)
    {
      fprintf (tla_fp, "TLATRACE seq=%llu ", ++tla_seq);
      va_start (ap, fmt);
      vfprintf (tla_fp, fmt, ap);
      va_end (ap);
      fputc ('\n', tla_fp);
      fflush (tla_fp);
    }
  tla_mtx.unlock ();
}
void
tla_tx (int tran_index)
{
  LOG_TDES *tdes;
  if (tran_index <= LOG_SYSTEM_TRAN_INDEX || tran_index >= NUM_TOTAL_TRAN_INDICES || log_Gl.trantable.all_tdes == NULL)
    {
      return;
    }
  tdes = log_Gl.trantable.all_tdes[tran_index];
  if (tdes == NULL)
    {
      return;
    }
  tla_trace ("a=Tx i=%d t=%d c=%d o=%llu l=%llu h=%lld rep=%d nrm=%d st=%d", tran_index, (int) tdes->trid,
	     tdes->client_id, (unsigned long long) tdes->mvccinfo.id,
	     (unsigned long long) log_Gl.mvcc_table.get_transaction_lowest_visible (tran_index),
	     (long long) (LSA_ISNULL (&tdes->head_lsa) ? -1 : tdes->head_lsa.pageid),
	     (int) BOOT_LOG_REPLICATOR_TYPE (tdes->client.client_type),
	     (int) BOOT_NORMAL_CLIENT_TYPE (tdes->client.client_type), (int) tdes->state);
}
void
tla_delay (const char *name)
{
  const char *d = getenv ("CUBRID_TLA_ARM_DIR");
  char path[PATH_MAX];
  FILE *f;
  int ms = 0;
  if (d == NULL)
    {
      return;
    }
  snprintf (path, sizeof (path), "%s/%s", d, name);
  f = fopen (path, "r");
  if (f == NULL)
    {
      return;
    }
  if (fscanf (f, "%d", &ms) != 1)
    {
      ms = 0;
    }
  fclose (f);
  tla_trace ("a=Delay n=%s ms=%d", name, ms);
  if (ms > 0)
    {
      usleep (ms * 1000);
    }
}
''')

# Arrive
ins('src/transaction/log_tran_table.c',
'''  tran_index =
    logtb_allocate_tran_index (thread_p, trid, state, client_credential, current_state, wait_msecs, isolation);
''', '''  tla_tx (tran_index);
''')
# Leave
ins('src/transaction/log_tran_table.c',
'''      tdes->trid = NULL_TRANID;
      tdes->client_id = -1;
      logtb_decrement_number_of_assigned_tran_indices ();
''', '''      tla_tx (tran_index);
''')
# own MVCCID
ins('src/transaction/log_tran_table.c',
'''      curr_mvcc_info->id = log_Gl.mvcc_table.get_new_mvccid ();
''', '''      tla_tx (tdes->tran_index);
''')
# complete: own reset
ins('src/transaction/log_tran_table.c',
'''  curr_mvcc_info->reset ();

  logtb_tran_clear_update_stats (&tdes->log_upd_stats);
''', '''  tla_tx (tran_index);
''')
# finders
ins('src/transaction/log_tran_table.c',
'''	  tran_index = i;
	  *trid = tdes->trid;
	  LSA_COPY (head_lsa, &tran_head_lsa);
	}
    }
''', '''  tla_trace ("a=P5f i=%d t=%d h=%lld", tran_index, (int) *trid, (long long) (LSA_ISNULL (head_lsa) ? -1 : head_lsa->pageid));
''')
ins('src/transaction/log_tran_table.c',
'''	  tran_index = i;
	  *trid = tdes->trid;
	  *mvccid = tran_mvccid;
	}
    }
''', '''  tla_trace ("a=P4f i=%d t=%d m=%llu", tran_index, (int) *trid, (unsigned long long) *mvccid);
''')
# R1
ins('src/transaction/log_tran_table.c',
'''      names->can_abort = (tdes->state == TRAN_ACTIVE && BOOT_NORMAL_CLIENT_TYPE (tdes->client.client_type));
      found = true;
    }
''', '''  tla_trace ("a=R1 i=%d t=%d found=%d c=%d ab=%d", tran_index, (int) trid, (int) found, found ? names->client_id : 0,
	     found ? (int) names->can_abort : 0);
''')
# R3 fail paths and pass
ins('src/transaction/log_tran_table.c',
'''  if (!names->can_abort || names->client_id == -1)
    {
''', '''      tla_trace ("a=R3 i=%d t=%d ok=0", tran_index, (int) trid);
''')
ins('src/transaction/log_tran_table.c',
'''  if (tdes == NULL || tdes->trid != trid || tdes->client_id != names->client_id || tdes->state != TRAN_ACTIVE)
    {
''', '''      tla_trace ("a=R3 i=%d t=%d ok=0", tran_index, (int) trid);
''')

def ins_mid(path, anchor, cut, text):
    p = os.path.join(W, path)
    s = open(p).read()
    if s.count(anchor) != 1:
        sys.exit("mid anchor count %d in %s" % (s.count(anchor), path))
    idx = s.index(anchor) + cut
    s = s[:idx] + text + s[idx:]
    open(p, 'w').write(s)

# R3 pass + R4 (fd4e24aed7: the check and the interrupt under TR_TABLE_CS read mode)
A = """  logtb_set_tran_index_interrupt (thread_p, tran_index, true);

  TR_TABLE_CS_EXIT (thread_p);

  if (css_shutdown_conn_by_tran_index_and_client_id"""
ins_mid('src/transaction/log_tran_table.c', A, 0, """  tla_trace ("a=R3 i=%d t=%d ok=1", tran_index, (int) trid);
  tla_delay ("ABORT");
""")
ins_mid('src/transaction/log_tran_table.c', A, len("  logtb_set_tran_index_interrupt (thread_p, tran_index, true);\n"),
"""  tla_trace ("a=R4 i=%d t=%d c=%d", tran_index, tdes != NULL ? (int) tdes->trid : 0, tdes != NULL ? tdes->client_id : 0);
""")
# R5s: the loaddb session fallback, with a delay before the lookup
ins('src/transaction/log_tran_table.c', "  return cubload::worker_manager_interrupt_session_of_tran (tran_index, trid);\n",
"""  tla_delay ("SESS");
  {
    bool tla_found = cubload::worker_manager_interrupt_session_of_tran (tran_index, trid);
    tla_trace ("a=R5s i=%d found=%d", tran_index, (int) tla_found);
    return tla_found;
  }
""", after=False)
# the session interrupt: every index it interrupts
ins('src/loaddb/load_session.cpp', """    if (m_tran_indexes.find (tran_index) == m_tran_indexes.end ()
	|| log_Gl.trantable.all_tdes[tran_index]->trid != trid)
      {
	return false;
      }
    for (auto &it : m_tran_indexes)
      {
	(void) logtb_set_tran_index_interrupt (thread_p, it, true);
""", """	tla_tx (it);
""")
ins('src/loaddb/load_session.cpp', '#include "memory_wrapper.hpp"\n', """extern void tla_tx (int tran_index);
""")

# R5 in connection_sr.c
ins('src/connection/connection_sr.c', """      END_EXCLUSIVE_ACCESS_ACTIVE_CONN_ANCHOR (r);
    }

  return error;
}

/*
 * css_get_request_id()""", """      if (client_id != -1)
	{
	  tla_trace ("a=R5 i=%d c=%d shut=%d", tran_index, client_id, (int) (error == NO_ERROR));
	}
""", after=False)

# Read / reset in mvcc_table.cpp
ins('src/transaction/mvcc_table.cpp', """	  oldest_active_set (m_transaction_lowest_visible_mvccids[tran_index], tran_index,
			     crt_status_lowest_active, oldest_active_event::BUILD_MVCC_INFO);
""", """	  tla_tx (tran_index);
""")
ins('src/transaction/mvcc_table.cpp', """  oldest_active_set (m_transaction_lowest_visible_mvccids[tran_index], tran_index, MVCCID_NULL,
		     oldest_active_event::RESET);
""", """  tla_tx (tran_index);
""")

# head in log_append.cpp
ins('src/transaction/log_append.cpp', """      if (LSA_ISNULL (&tdes->head_lsa))
	{
	  LSA_COPY (&tdes->head_lsa, &tdes->tail_lsa);
""", """	  tla_tx (tdes->tran_index);
""")

# End: new trid sites in log_manager.c (all four)
pm = os.path.join(W, 'src/transaction/log_manager.c')
s2 = open(pm).read()
k = s2.count("(void) logtb_get_new_tran_id (thread_p, tdes);\n")
if k != 4:
    sys.exit("log_manager new trid count %d" % k)
s2 = s2.replace("(void) logtb_get_new_tran_id (thread_p, tdes);\n", "(void) logtb_get_new_tran_id (thread_p, tdes);\n tla_tx (tdes->tran_index);\n")
open(pm, 'w').write(s2)

LPB = 'src/transaction/log_page_buffer.c'
P0A = "  vacuum_first_pageid = vacuum_min_log_pageid_to_keep (thread_p);\n\n#if defined(SERVER_MODE)\n  /* Find, also before locking LOG_CS"
ins_mid(LPB, P0A, 0, "  tla_lock ();\n")
ins_mid(LPB, P0A, len("  vacuum_first_pageid = vacuum_min_log_pageid_to_keep (thread_p);\n"), "  tla_trace (\"a=P0 kf=%lld\", (long long) vacuum_first_pageid);\n  tla_unlock ();\n")
ins(LPB, "  undo_tran_index = logtb_find_tran_of_smallest_lsa (thread_p, &undo_trid, &undo_head_lsa);\n",
    "  tla_trace (\"a=P4 bm=%llu i=%d t=%d m=%llu\", (unsigned long long) vacuum_blocking_mvccid, snapshot_tran_index, (int) snapshot_trid, (unsigned long long) snapshot_mvccid);\n",
    after=False)
ins(LPB, "  undo_tran_index = logtb_find_tran_of_smallest_lsa (thread_p, &undo_trid, &undo_head_lsa);\n",
    "  tla_trace (\"a=P5 i=%d t=%d h=%lld\", undo_tran_index, (int) undo_trid, (long long) (LSA_ISNULL (&undo_head_lsa) ? -1 : undo_head_lsa.pageid));\n")
# early returns inside LOG_CS
ins_mid(LPB, """      LOG_CS_EXIT (thread_p);
      return 0;
    }

  if (!prm_get_bool_value (PRM_ID_FORCE_REMOVE_LOG_ARCHIVES))""", 0, "      tla_trace (\"a=P6 early=1\");\n      tla_trace (\"a=PEnd\");\n")
# r4: the two returns with no log copier report -1436 (b0ce08a153): P6 early=2 with the counts, PEnd after the report
for ind, pre in (("\t  ", "\t  /* no log copier is attached: the archives are kept for HA, and only their size is reported */\n"),
                 ("\t      ", "")):
    A = (pre + ind + "num_arv_left = log_Gl.hdr.nxarv_num - (log_Gl.hdr.last_deleted_arv_num + 1);\n"
         + ind + "LOG_CS_EXIT (thread_p);\n"
         + ind + "logpb_report_archives_exceed_max_total_size (num_arv_left,\n")
    ins_mid(LPB, A, len(pre) + len(A[len(pre):].split("\n")[0]) + 1,
            ind + "tla_trace (\"a=P6 early=2 nx=%d ld=%d left=%d\", log_Gl.hdr.nxarv_num, log_Gl.hdr.last_deleted_arv_num, num_arv_left);\n")
    B = ind + "return 0;\t\t/* none is deleted */\n"
    p = os.path.join(W, LPB)
    t = open(p).read()
    k = t.index(pre + A[len(pre):].split("\n")[0])
    k = t.index(B, k)
    t = t[:k] + ind + "tla_trace (\"a=PEnd\");\n" + t[k:]
    open(p, 'w').write(t)
ins_mid(LPB, """  num_arv_left = log_Gl.hdr.nxarv_num - (log_Gl.hdr.last_deleted_arv_num + 1);
#endif /* SERVER_MODE */

  LOG_CS_EXIT (thread_p);""", len("  num_arv_left = log_Gl.hdr.nxarv_num - (log_Gl.hdr.last_deleted_arv_num + 1);\n"),
    "  tla_trace (\"a=P6 nx=%d ld=%d w=%d s=%d u=%d sc=%d mv=%d left=%d\", log_Gl.hdr.nxarv_num, log_Gl.hdr.last_deleted_arv_num, last_arv_num_wanted, num_arv_held_for_snapshot, num_arv_held_for_undo, log_Gl.hdr.last_arv_num_for_syscrashes, min_arv_required_for_vacuum, num_arv_left);\n")
ins(LPB, "  if (reported_trid[kind] != trid || reported_num_arv_held[kind] != num_arv_held)\n",
    "  tla_trace (\"a=Note i=%d k=%d t=%d n=%d rt=%d rn=%d\", tran_index, kind, (int) trid, num_arv_held, (int) reported_trid[kind], reported_num_arv_held[kind]);\n",
    after=False)
ins(LPB, "\t      (long long) size_held, (long long) total_size, (long long) max_total_size);\n", "      tla_trace (\"a=Ab i=%d t=%d tot=%lld\", tran_index, (int) trid, (long long) total_size);\n")
# checkpoint wakes: at the abort, and when the aborted transaction is seen gone
ins(LPB, "      logpb_Tran_aborted_for_archives[kind] = trid;\n      log_wakeup_checkpoint_daemon ();\n", "      tla_trace (\"a=Wk1 t=%d k=%d\", (int) trid, kind);\n")
ins(LPB, "\t  logpb_Tran_aborted_for_archives[kind] = NULL_TRANID;\n\t  log_wakeup_checkpoint_daemon ();\n", "\t  tla_trace (\"a=Wk2 k=%d\", kind);\n", after=False)
# -1436
ins(LPB, "      reported_num_arv = num_arv;\n", "      tla_trace (\"a=N36 n=%d tot=%lld\", num_arv, (long long) total_size);\n")
ins_mid(LPB, "  return deleted_count;\n}\n\n/*\n * logpb_remove_archive_logs - ", 0, "  tla_trace (\"a=PEnd\");\n")
ins(LPB, "  log_Gl.hdr.nxarv_num++;\n  log_Gl.hdr.nxarv_pageid = last_pageid + 1;\n", "", after=True)
ins_mid(LPB, "  log_Gl.hdr.nxarv_num++;\n  log_Gl.hdr.nxarv_pageid = last_pageid + 1;\n", len("  log_Gl.hdr.nxarv_num++;\n"),
    "  tla_trace (\"a=Arch nx=%d f=%lld l=%lld\", log_Gl.hdr.nxarv_num, (long long) log_Gl.hdr.nxarv_pageid, (long long) last_pageid);\n")
ins(LPB, "      log_Gl.hdr.last_arv_num_for_syscrashes = log_Gl.hdr.nxarv_num;\n", "      tla_trace (\"a=Syscr sc=%d\", log_Gl.hdr.last_arv_num_for_syscrashes);\n")
ins(LPB, "\t  log_Gl.hdr.last_arv_num_for_syscrashes = last_arv_num_not_needed + 1;\n", "\t  tla_trace (\"a=Syscr sc=%d\", log_Gl.hdr.last_arv_num_for_syscrashes);\n")


VAC = 'src/query/vacuum.c'
# P13: the block and the MVCCID read together under blocked_mutex, the block compared with vacuum_first_pageid
ins(VAC, "  vacuum_Data.blocked_mutex.lock ();\n  if (vacuum_Data.blocked_blockid != VACUUM_NULL_LOG_BLOCKID\n",
    "  tla_delay (\"VGB\");\n", after=False)
ins(VAC, "  vacuum_Data.blocked_mutex.unlock ();\n\n  return blocking_mvccid;\n",
    "  tla_trace (\"a=P13 b=%lld p=%lld kp=%lld m=%llu r=%llu\", (long long) vacuum_Data.blocked_blockid, (long long) (vacuum_Data.blocked_blockid == VACUUM_NULL_LOG_BLOCKID ? -1 : VACUUM_FIRST_LOG_PAGEID_IN_BLOCK (vacuum_Data.blocked_blockid)), (long long) kept_log_pageid, (unsigned long long) vacuum_Data.blocked_oldest_visible_mvccid, (unsigned long long) blocking_mvccid);\n",
    after=False)
# MW12: the master stores both under blocked_mutex
ins(VAC, "              vacuum_Data.blocked_blockid = m_cursor.get_current_entry ().get_blockid ();\n",
    "              tla_trace (\"a=MW12 m=%llu nw=%llu b=%lld p=%lld\", (unsigned long long) vacuum_Data.blocked_oldest_visible_mvccid, (unsigned long long) m_cursor.get_current_entry ().newest_mvccid, (long long) vacuum_Data.blocked_blockid, (long long) VACUUM_FIRST_LOG_PAGEID_IN_BLOCK (vacuum_Data.blocked_blockid));\n")
ins(VAC, "      vacuum_Data.blocked_oldest_visible_mvccid = MVCCID_NULL;\n", "      tla_trace (\"a=MW0\");\n")

ins(VAC, "  if (vacuum_is_empty ())\n    {\n      // keep starting with next after last_blockid ()\n", "  tla_lock ();\n", after=False)
ins_mid(VAC, "  vacuum_er_log (VACUUM_ER_LOG_VACUUM_DATA,\n\t\t \"Update keep_from_log_pageid to %lld \"", 0,
    "  tla_trace (\"a=Vac kf=%lld\", (long long) vacuum_Data.keep_from_log_pageid);\n  tla_unlock ();\n")
print("patched")


# r3: the loaddb worker's client after set_ids (its client type decides can_abort)
ins('src/loaddb/load_session.cpp', "\tworker_tdes->client.set_ids (session_tdes->client);\n", "\ttla_tx (tran_index);\n")
print("patched worker set_ids")
