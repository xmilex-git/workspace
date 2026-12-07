# TLATRACE instrumentation of the scratch worktree cas-fold-v2-fp684-instr (workspace #684 trace validation):
# only adds lines. Events go to the file named by CUBRID_TLA_TRACE (opened once), one line each, seq from one atomic.
P='/home/cubrid/dev/cubrid-worktree/cas-fold-v2-fp684-instr/src/transaction/lock_manager.c'
s=open(P).read()
def ins_after(a,b,cnt=1):
    global s
    assert s.count(a)==cnt,(a[:70],s.count(a)); s=s.replace(a,a+b)
def ins_before(a,b,cnt=1):
    global s
    assert s.count(a)==cnt,(a[:70],s.count(a)); s=s.replace(a,b+a)

ins_after('''static std::atomic<int> lk_Fp_close_count[LK_FP_CLOSE_PARTITIONS];
// *INDENT-ON*
''','''
/* TLATRACE */
static std::atomic<UINT64> lk_Tla_seq;
static FILE *lk_Tla_fp = NULL;
static pthread_once_t lk_Tla_once = PTHREAD_ONCE_INIT;
static thread_local int lk_Tla_reader = 0;	/* the thread is inside lock_fp_enter_class_res */
static void
lk_tla_open (void)
{
  const char *path = getenv ("CUBRID_TLA_TRACE");
  if (path != NULL && path[0] != '\\0')
    {
      lk_Tla_fp = fopen (path, "a");
    }
}
#define LK_TLA(oidp, tran, ...) \\
  do { \\
    pthread_once (&lk_Tla_once, lk_tla_open); \\
    if (lk_Tla_fp != NULL) \\
      { \\
	char tla_buf_[256]; \\
	int tla_n_ = snprintf (tla_buf_, sizeof (tla_buf_), "TLATRACE seq=%llu c=%d.%d.%d p=t%d ", \\
			       (unsigned long long) lk_Tla_seq.fetch_add (1), (int) (oidp)->volid, (int) (oidp)->pageid, \\
			       (int) (oidp)->slotid, (int) (tran)); \\
	tla_n_ += snprintf (tla_buf_ + tla_n_, sizeof (tla_buf_) - tla_n_, __VA_ARGS__); \\
	tla_buf_[tla_n_++] = '\\n'; \\
	fwrite (tla_buf_, 1, tla_n_, lk_Tla_fp); \\
	fflush (lk_Tla_fp); \\
      } \\
  } while (0)
static inline const char *
lk_tla_mode (LOCK m)
{
  return m == IS_LOCK ? "IS" : m == IX_LOCK ? "IX" : m == SCH_S_LOCK ? "SCHS" : m == S_LOCK ? "S" : m == SIX_LOCK ? "SIX"
    : m == X_LOCK ? "X" : m == SCH_M_LOCK ? "SCHM" : m == BU_LOCK ? "BU" : m == NULL_LOCK ? "none" : "other";
}
''')

# non2pl entry count (URInc)
ins_after('''      lock_fp_close_count (&entry_ptr->key_oid).fetch_add (1, std::memory_order_seq_cst);
      entry_ptr->holds_close_count = true;
''','''      LK_TLA (&entry_ptr->key_oid, tran_index, "a=N2Add");
''')

# lock_fp_try_grant: the three exits, inside hold_mutex
ins_before('''	  pthread_mutex_unlock (&tran_lock->hold_mutex);

	  perfmon_inc_stat (thread_p, PSTAT_LK_NUM_ACQUIRED_ON_OBJECTS);''','''	  LK_TLA (oid, tran_index, "a=Find m=%s o=none fast=1 g=%s", lk_tla_mode (lock), lk_tla_mode (lock));
''')
ins_before('''	  pthread_mutex_unlock (&tran_lock->hold_mutex);

	  perfmon_inc_stat (thread_p, PSTAT_LK_NUM_RE_REQUESTED_ON_OBJECTS);
	  return true;''','''	  LK_TLA (oid, tran_index, "a=Find m=%s o=fp fast=1 g=%s", lk_tla_mode (lock), lk_tla_mode (new_mode));
''')
ins_before('''  pthread_mutex_unlock (&tran_lock->hold_mutex);
  return false;
}

/*
 * lock_fp_transfer_one ()''','''  LK_TLA (oid, tran_index, "a=Find m=%s o=%s fast=0 g=none", lk_tla_mode (lock),
	  entry_ptr == NULL ? "none" : entry_ptr->is_fastpath ? "fp" : "sh");
''')
# transfer one
ins_before('''  /* the owner's release reads is_fastpath with no mutex and must then see res_head */''','''  LK_TLA (&entry_ptr->key_oid, entry_ptr->tran_index, "a=Move g=%s", lk_tla_mode (entry_ptr->granted_mode));
''')
# fastpath release
ins_before('''  tran_lock->fp_count--;
  assert (tran_lock->fp_count >= 0);
  entry_ptr->is_fastpath = false;
  pthread_mutex_unlock (&tran_lock->hold_mutex);''','''  LK_TLA (&entry_ptr->key_oid, tran_index, "a=FpRel");
''')
# reader
ins_after('''  lock_fp_close_count (class_oid).fetch_add (1, std::memory_order_seq_cst);

  (void) lk_Gl.m_obj_hash_table.find_or_insert (thread_p, search_key, res_ptr);''','''
  LK_TLA (class_oid, 0, "a=RdIn");''')
ins_after('''  lock_fp_transfer_all (res_ptr, class_oid);
  return res_ptr;''','')  # anchor check only
s=s.replace('''  lock_fp_transfer_all (res_ptr, class_oid);
  return res_ptr;''','''  lock_fp_transfer_all (res_ptr, class_oid);
  LK_TLA (class_oid, 0, "a=RdRead");
  return res_ptr;''')
ins_before('''  lock_fp_close_count (class_oid).fetch_sub (1, std::memory_order_seq_cst);
}

/* lock_fp_transfer_every_class ()''','''  LK_TLA (class_oid, 0, "a=RdOut");
''')
# request: raise
ins_after('''		  lock_fp_close_count (oid).fetch_add (1, std::memory_order_seq_cst);
		  fp_counted = true;
''','''		  LK_TLA (oid, tran_index, "a=Raise");
''')
# sleep (res_mutex held)
ins_before('''	  thread_lock_entry (entry_ptr->thrd_entry);
	  if (is_res_mutex_locked)
	    {
	      pthread_mutex_unlock (&res_ptr->res_mutex);
	    }
	  ret_val = lock_suspend (thread_p, entry_ptr, wait_msecs);''','''	  if (res_ptr->key.type == LOCK_RESOURCE_CLASS || res_ptr->key.type == LOCK_RESOURCE_ROOT_CLASS)
	    {
	      LK_TLA (&res_ptr->key.oid, tran_index, "a=Sleep b=%s holder=%d", lk_tla_mode (entry_ptr->blocked_mode),
		      entry_ptr->granted_mode != NULL_LOCK ? 1 : 0);
	    }
''')
ins_after('''	  ret_val = lock_suspend (thread_p, entry_ptr, wait_msecs);
''','''	  if (!is_transaction_lock && (class_oid == NULL || OID_IS_ROOTOID (class_oid)))
	    {
	      LK_TLA (oid, tran_index, "a=Resume ok=%d", ret_val == LOCK_RESUMED ? 1 : 0);
	    }
''')
# end of request
ins_before('''  if (fp_counted)
    {
      if (ret_val == LK_GRANTED && *entry_addr_ptr != NULL && !(*entry_addr_ptr)->holds_close_count)''','''  if (!is_transaction_lock && (class_oid == NULL || OID_IS_ROOTOID (class_oid)))
    {
      LK_TLA (oid, tran_index, "a=Ret ok=%d counted=%d g=%s", ret_val == LK_GRANTED ? 1 : 0, fp_counted ? 1 : 0,
	      (ret_val == LK_GRANTED && *entry_addr_ptr != NULL) ? lk_tla_mode ((*entry_addr_ptr)->granted_mode) : "none");
    }
''')
# unlock: the unlocked read
ins_before('''  if (__atomic_load_n (&entry_ptr->is_fastpath, __ATOMIC_ACQUIRE))
    {
      /* read with no mutex: both ways check it again under hold_mutex */''','''  {
    const bool tla_fp = __atomic_load_n (&entry_ptr->is_fastpath, __ATOMIC_ACQUIRE);
    if (tla_fp || entry_ptr->res_head->key.type == LOCK_RESOURCE_CLASS
	|| entry_ptr->res_head->key.type == LOCK_RESOURCE_ROOT_CLASS)
      {
	LK_TLA (&entry_ptr->key_oid, tran_index, "a=Unlock rf=%d k=%s blocked=%d", tla_fp ? 1 : 0,
		release_flag ? "commit" : move_to_non2pl ? "non2pl" : "plain", entry_ptr->blocked_mode != NULL_LOCK ? 1 : 0);
      }
  }
''')
# shared release: holder removed (URLock) / waiter removed (GiveUpClean)
ins_before('''	  /* free the lock entry */
	  lock_free_entry (tran_index, t_entry, &lk_Gl.obj_free_entry_list, curr);

	  if (from_whom != NULL)''','''	  if (res_ptr->key.type == LOCK_RESOURCE_CLASS || res_ptr->key.type == LOCK_RESOURCE_ROOT_CLASS)
	    {
	      LK_TLA (&res_ptr->key.oid, tran_index, "a=Clean w=1");
	    }
''')
ins_before('''  if (release_flag == false && curr->count > 0)
    {
      /* The current transaction was a blocked holder. lock timeout is called or it is selected as a deadlock victim */''','''  if (res_ptr->key.type == LOCK_RESOURCE_CLASS || res_ptr->key.type == LOCK_RESOURCE_ROOT_CLASS)
    {
      if (release_flag == false && curr->count > 0)
	{
	  LK_TLA (&res_ptr->key.oid, tran_index, "a=Clean w=0");
	}
      else
	{
	  LK_TLA (&res_ptr->key.oid, tran_index, "a=Rel k=%s", release_flag ? "commit" : move_to_non2pl ? "non2pl" : "plain");
	}
    }
''')
# demote
ins_after('''  /* demote the class lock(granted mode) of the lock entry */
  holder->granted_mode = to_be_lock;
''','''  LK_TLA (&holder->key_oid, holder->tran_index, "a=Demote g=%s", lk_tla_mode (to_be_lock));
''')
ins_after('''      holder->holds_close_count = false;
      lock_fp_close_count (&holder->key_oid).fetch_sub (1, std::memory_order_seq_cst);
''','''      LK_TLA (&holder->key_oid, holder->tran_index, "a=DemoteDrop");
''')
# free entry drop
ins_after('''      lock_entry->holds_close_count = false;
      lock_fp_close_count (&lock_entry->key_oid).fetch_sub (1, std::memory_order_seq_cst);
''','''      LK_TLA (&lock_entry->key_oid, tran_index, "a=FreeDrop n2=%d", lock_entry->count == 0 && lock_entry->blocked_mode == NULL_LOCK ? 1 : 0);
''')
# end drop / flag
ins_after('''	  (*entry_addr_ptr)->holds_close_count = true;
''','''	  LK_TLA (oid, tran_index, "a=End flag=1");
''')
ins_after('''	  lock_fp_close_count (oid).fetch_sub (1, std::memory_order_seq_cst);
	}
    }

  if (entry_ptr != NULL && ret_val == LK_GRANTED)''','')
s=s.replace('''	  lock_fp_close_count (oid).fetch_sub (1, std::memory_order_seq_cst);
	}
    }

  if (entry_ptr != NULL && ret_val == LK_GRANTED)''','''	  lock_fp_close_count (oid).fetch_sub (1, std::memory_order_seq_cst);
	  LK_TLA (oid, tran_index, "a=End flag=0");
	}
    }

  if (entry_ptr != NULL && ret_val == LK_GRANTED)''')
# non2pl removal at commit
ins_before('''  /* free the lock entry */
  lock_free_entry (tran_index, t_entry, &lk_Gl.obj_free_entry_list, curr);

  if (res_ptr->holder == NULL && res_ptr->waiter == NULL && res_ptr->non2pl == NULL)
    {
      (void) lock_remove_resource (thread_p, res_ptr);
    }
  else
    {
      pthread_mutex_unlock (&res_ptr->res_mutex);
    }

}''','''  if (res_ptr->key.type == LOCK_RESOURCE_CLASS || res_ptr->key.type == LOCK_RESOURCE_ROOT_CLASS)
    {
      LK_TLA (&res_ptr->key.oid, tran_index, "a=N2Rm");
    }
''')
open(P,'w').write(s)
print('ok')
