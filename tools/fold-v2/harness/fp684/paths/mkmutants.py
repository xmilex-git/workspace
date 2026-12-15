#!/usr/bin/env python3
"""Write unit_tests/tla_paths/CBRD-27430-fp684/mutants/<Mutant>.patch: each mutant of ClassLockFp planted in the
worktree's lock_manager.c (the working tree file, sites included). Only reads the source; patches via diff -u."""
import os, subprocess, sys

W = '/home/cubrid/dev/cubrid-worktree/cas-fold-v2-fp684'
F = 'src/transaction/lock_manager.c'
OUT = os.path.join(W, 'unit_tests/tla_paths/CBRD-27430-fp684/mutants')
SCRATCH = "/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fp684/paths/mutant-src"
src = open(os.path.join(W, F)).read()


def rep(s, a, b, cnt=1):
    assert s.count(a) == cnt, (a[:90], s.count(a))
    return s.replace(a, b)


M = {}

M['always_slow'] = [('''      if (is_weak && lock_fp_reads_zero (oid)
	  && (entry_ptr''', '''      if (is_weak && lock_fp_reads_zero (oid) && false	/* mutant always_slow */
	  && (entry_ptr''')]

M['demote_dec_first'] = [('''  holder->granted_mode = to_be_lock;
  if (holder->holds_close_count && lock_fp_is_weak_mode (to_be_lock) && holder->blocked_mode == NULL_LOCK)
    {
      /* after the mode is lowered: a weak request that reads 0 must not meet the strong mode */
      LOCK_FP_ENTRY_STEP ("lockfp.lowered", holder);
      holder->holds_close_count = false;
      lock_fp_close_count (&holder->key_oid).fetch_sub (1, std::memory_order_seq_cst);
      LOCK_FP_ENTRY_STEP ("lockfp.ddone", holder);
    }
''', '''  if (holder->holds_close_count && lock_fp_is_weak_mode (to_be_lock) && holder->blocked_mode == NULL_LOCK)
    {
      /* mutant demote_dec_first: the count is dropped before the mode is lowered */
      holder->holds_close_count = false;
      lock_fp_close_count (&holder->key_oid).fetch_sub (1, std::memory_order_seq_cst);
      LOCK_FP_ENTRY_STEP ("lockfp.lowered", holder);
      holder->granted_mode = to_be_lock;
      LOCK_FP_ENTRY_STEP ("lockfp.ddone", holder);
    }
  holder->granted_mode = to_be_lock;
''')]

M['demote_no_settle'] = [('''  /* grant the blocked holders and blocked waiters */
  lock_grant_blocked_holder (thread_p, res_ptr);
  (void) lock_grant_blocked_waiter (thread_p, res_ptr);

  pthread_mutex_unlock (&res_ptr->res_mutex);

  return NO_ERROR;
}''', '''  /* mutant demote_no_settle: no grant after the demotion */

  pthread_mutex_unlock (&res_ptr->res_mutex);

  return NO_ERROR;
}''')]

M['free_before_non2pl'] = [('''      LOCK_FP_ENTRY_STEP ("lockfp.unlinked", curr);

      /* If it's not the end of transaction, it's a non2pl lock */
      if (release_flag == false && move_to_non2pl == true)
	{
	  (void) lock_add_non2pl_lock (thread_p, res_ptr, tran_index, curr->granted_mode);
	}
      /* free the lock entry */
      lock_free_entry (tran_index, t_entry, &lk_Gl.obj_free_entry_list, curr);''', '''      LOCK_FP_ENTRY_STEP ("lockfp.unlinked", curr);

      /* mutant free_before_non2pl: the released entry is freed before its non2pl entry is added */
      {
	const LOCK mutant_mode = curr->granted_mode;
	lock_free_entry (tran_index, t_entry, &lk_Gl.obj_free_entry_list, curr);
	if (release_flag == false && move_to_non2pl == true)
	  {
	    (void) lock_add_non2pl_lock (thread_p, res_ptr, tran_index, mutant_mode);
	  }
      }''')]

M['h1_no_transfer_existing_holder'] = [('''	      if (entry_ptr != NULL && !fp_is_fastpath && !fp_closes)''',
                                        '''	      if (entry_ptr != NULL && !fp_is_fastpath)	/* mutant h1_no_transfer_existing_holder */''')]

M['h2_double_count_retry'] = [('''	      if (fp_closes && !fp_counted)''', '''	      if (fp_closes)	/* mutant h2_double_count_retry */''')]

M['h3_reader_no_transfer'] = [('''      lock_initialize_resource_as_allocated (res_ptr, NULL_LOCK);
    }
  lock_fp_transfer_all (res_ptr, class_oid);
  return res_ptr;''', '''      lock_initialize_resource_as_allocated (res_ptr, NULL_LOCK);
    }
  /* mutant h3_reader_no_transfer: the holder list is read with the fastpath entries outside it */
  return res_ptr;''')]

M['no_counter_check'] = [('''      if (is_weak && lock_fp_reads_zero (oid)
	  && (entry_ptr''', '''      if (is_weak && (lock_fp_reads_zero (oid), true)	/* mutant no_counter_check */
	  && (entry_ptr'''),
                         ('''      if (new_mode == entry_ptr->granted_mode || lock_fp_reads_zero (oid))''',
                          '''      if (new_mode == entry_ptr->granted_mode || (lock_fp_reads_zero (oid), true))	/* mutant no_counter_check */''')]

M['no_drop_on_failure'] = [('''	  (*entry_addr_ptr)->holds_close_count = true;
	}
      else
	{
	  lock_fp_close_count (oid).fetch_sub (1, std::memory_order_seq_cst);
	}''', '''	  (*entry_addr_ptr)->holds_close_count = true;
	}
      /* mutant no_drop_on_failure: a request that is not granted keeps its count */''')]

M['non2pl_not_counted'] = [('''      lock_fp_close_count (&entry_ptr->key_oid).fetch_add (1, std::memory_order_seq_cst);
      entry_ptr->holds_close_count = true;
    }''', '''      /* mutant non2pl_not_counted: a class non2pl entry holds no count */
    }''')]

M['read_outside_mutex'] = [('''  pthread_mutex_lock (&tran_lock->hold_mutex);
  LOCK_FP_STEP ("lockfp.locked", oid);
''', '''  /* mutant read_outside_mutex: the count is read before hold_mutex is taken */
  LOCK_FP_STEP ("lockfp.locked", oid);
  const bool mutant_zero = lock_fp_reads_zero (oid);
  pthread_mutex_lock (&tran_lock->hold_mutex);
  LOCK_FP_STEP ("lockfp.locked", oid);
'''), ('''      if (is_weak && lock_fp_reads_zero (oid)
	  && (entry_ptr''', '''      if (is_weak && mutant_zero
	  && (entry_ptr'''), ('''      if (new_mode == entry_ptr->granted_mode || lock_fp_reads_zero (oid))''',
                           '''      if (new_mode == entry_ptr->granted_mode || mutant_zero)''')]

M['reader_no_count'] = [('''  lock_fp_close_count (class_oid).fetch_add (1, std::memory_order_seq_cst);
  LOCK_FP_STEP ("lockfp.kraised", class_oid);''', '''  /* mutant reader_no_count: the count is not raised over the read */
  LOCK_FP_STEP ("lockfp.kraised", class_oid);'''),
                        ('''      assert (false);
      lock_fp_close_count (class_oid).fetch_sub (1, std::memory_order_seq_cst);
      return NULL;
    }
  LOCK_FP_STEP ("lockfp.kres", class_oid);''', '''      assert (false);
      return NULL;
    }
  LOCK_FP_STEP ("lockfp.kres", class_oid);'''),
                        ('''  LOCK_FP_STEP ("lockfp.kread", class_oid);
  lock_fp_close_count (class_oid).fetch_sub (1, std::memory_order_seq_cst);
}''', '''  LOCK_FP_STEP ("lockfp.kread", class_oid);
}''')]

M['release_no_recheck'] = [('''  if (!entry_ptr->is_fastpath)
    {
      pthread_mutex_unlock (&tran_lock->hold_mutex);
      LOCK_FP_ENTRY_STEP ("lockfp.ugone", entry_ptr);
      return false;
    }''', '''  if (!entry_ptr->is_fastpath)
    {
      /* mutant release_no_recheck: the entry moved into the holder list is taken as released */
      pthread_mutex_unlock (&tran_lock->hold_mutex);
      LOCK_FP_ENTRY_STEP ("lockfp.ugone", entry_ptr);
      return true;
    }''')]

M['res_inside_hold'] = [('''  pthread_mutex_unlock (&tran_lock->hold_mutex);
  LOCK_FP_STEP ("lockfp.refused", oid);
  return false;
}''', '''  /* mutant res_inside_hold: hold_mutex is kept until the resource mutex is taken */
  LOCK_FP_STEP ("lockfp.refused", oid);
  return false;
}'''), ('''		  *entry_addr_ptr = entry_ptr;
		  ret_val = LK_GRANTED;
		  state = LK_S_DONE;
		  break;
		}
''', '''		  *entry_addr_ptr = entry_ptr;
		  ret_val = LK_GRANTED;
		  state = LK_S_DONE;
		  break;
		}
	      mutant_hold = &lk_Gl.tran_lock_table[tran_index].hold_mutex;
'''), ('''		  /* Its entry is in the holder list: avoid the expensive resource mutex. */
		  res_ptr = entry_ptr->res_head;''', '''		  /* Its entry is in the holder list: avoid the expensive resource mutex. */
		  pthread_mutex_unlock (mutant_hold);
		  mutant_hold = NULL;
		  res_ptr = entry_ptr->res_head;'''), ('''	  /* Find or insert also locks the resource mutex. */
	  is_res_mutex_locked = true;
	  LOCK_FP_STEP ("lockfp.res", oid);''', '''	  /* Find or insert also locks the resource mutex. */
	  is_res_mutex_locked = true;
	  if (mutant_hold != NULL)
	    {
	      pthread_mutex_unlock (mutant_hold);
	      mutant_hold = NULL;
	    }
	  LOCK_FP_STEP ("lockfp.res", oid);'''), ('''  bool fp_counted = false;	/* this request raised the class's close count */''',
                                           '''  bool fp_counted = false;	/* this request raised the class's close count */
  pthread_mutex_t *mutant_hold = NULL;''')]

M['scan_no_hold_mutex'] = [('''      /* fp_count is read under hold_mutex: a request that read a count of 0 may be linking its entry */
      pthread_mutex_lock (&tran_lock->hold_mutex);
      if (tran_lock->fp_count > 0)''', '''      /* mutant scan_no_hold_mutex: the hold list is scanned without its hold_mutex */
      if (tran_lock->fp_count > 0)'''), ('''		      lock_fp_transfer_one (res_ptr, entry_ptr, tran_lock);
		      break;
		    }
		}
	    }
	}
      pthread_mutex_unlock (&tran_lock->hold_mutex);
      LOCK_FP_SCAN_STEP (tran_lock);''', '''		      lock_fp_transfer_one (res_ptr, entry_ptr, tran_lock);
		      break;
		    }
		}
	    }
	}
      LOCK_FP_SCAN_STEP (tran_lock);''')]

os.makedirs(OUT, exist_ok=True)
os.makedirs(SCRATCH, exist_ok=True)
orig = os.path.join(SCRATCH, 'orig.c')
open(orig, 'w').write(src)
only = sys.argv[1:]
for name, edits in M.items():
    if only and name not in only:
        continue
    s = src
    for a, b in edits:
        s = rep(s, a, b)
    mod = os.path.join(SCRATCH, name + '.c')
    open(mod, 'w').write(s)
    r = subprocess.run(['diff', '-u', '--label', 'a/' + F, '--label', 'b/' + F, orig, mod], stdout=subprocess.PIPE)
    assert r.returncode == 1, name
    open(os.path.join(OUT, name + '.patch'), 'w').write(r.stdout.decode())
    print('wrote', name)
