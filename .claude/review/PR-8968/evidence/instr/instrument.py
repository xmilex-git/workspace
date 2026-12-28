#!/usr/bin/env python3
"""Add review-only TLATRACE events and env-gated hooks to a CUBRID worktree (PR 8968). Adds lines only."""
import sys, shutil, os

root, variant = sys.argv[1], sys.argv[2]   # variant: head | base
assert variant in ("head", "base")
here = os.path.dirname(os.path.abspath(__file__))
shutil.copy(os.path.join(here, "tla_trace.hpp"), os.path.join(root, "src/base/tla_trace.hpp"))

def edit(rel, anchor, text, where="after", scope=None):
    p = os.path.join(root, rel)
    s = open(p).read()
    base = 0
    if scope is not None:
        assert s.count(scope) == 1, f"{rel}: scope not unique: {scope!r}"
        base = s.index(scope)
    n = s[base:].count(anchor) if scope is None else (1 if anchor in s[base:] else 0)
    assert n == 1, f"{rel}: anchor found {n} times: {anchor[:80]!r}"
    i = s.index(anchor, base)
    if where == "after":
        s = s[: i + len(anchor)] + text + s[i + len(anchor):]
    else:
        s = s[:i] + text + s[i:]
    open(p, "w").write(s)

THR = "(thread_get_thread_entry_info () != NULL ? thread_get_thread_entry_info ()->index : -1)"

# include the header right after the first #include of each file
for rel, first in [
    ("src/query/xasl_cache.c", '#include "xasl_cache.h"\n'),
    ("src/query/query_manager.c", '#include "config.h"\n'),
    ("src/query/stream_to_xasl.c", '#include "config.h"\n'),
    ("src/query/partition.c", '#include <assert.h>\n'),
    ("src/query/parallel/px_worker_manager.cpp", '#include "px_worker_manager.hpp"\n'),
    ("src/query/parallel/px_scan/px_scan_task.cpp", '#include "px_scan_task.hpp"\n'),
]:
    edit(rel, first, '#include "tla_trace.hpp"\n')

# ---- xasl_cache.c: fix (lookup), unfix, recompile, mark deleted
X = "src/query/xasl_cache.c"
edit(X, "  XCACHE_STAT_INC (NULL, fix);\n",
     f'  tla_trace ("a=Fix thr=%d ent=%p sha=%08x cf=%08x", {THR}, (void *) entry_key, entry_key->sha1.h[0], cache_flag + 1);\n')
edit(X, """  while (!XCACHE_ATOMIC_CAS_CACHE_FLAG (&xcache_entry->xasl_id, cache_flag, new_cache_flag));

  xcache_log ("unfix entry: \\n\"""",
     f'''  tla_trace ("a=Unfix thr=%d ent=%p sha=%08x cf=%08x del=%d", {THR}, (void *) &xcache_entry->xasl_id, xcache_entry->xasl_id.sha1.h[0], new_cache_flag, (int) (new_cache_flag == XCACHE_ENTRY_DELETED_BY_ME));
''', where="before")
# the anchor above is the CAS line + log; insert after the CAS line instead
s = open(os.path.join(root, X)).read()
bad = s.index("  tla_trace (\"a=Unfix")
# move: the inserted line landed before the CAS loop end; fix by re-ordering
line_end = s.index("\n", bad) + 1
inserted = s[bad:line_end]
s = s[:bad] + s[line_end:]
anchor = "  while (!XCACHE_ATOMIC_CAS_CACHE_FLAG (&xcache_entry->xasl_id, cache_flag, new_cache_flag));\n\n  xcache_log (\"unfix entry: \\n\""
assert s.count(anchor) == 1
j = s.index(anchor) + len("  while (!XCACHE_ATOMIC_CAS_CACHE_FLAG (&xcache_entry->xasl_id, cache_flag, new_cache_flag));\n")
s = s[:j] + inserted + s[j:]
open(os.path.join(root, X), "w").write(s)

edit(X, "      inserted = xcache_Hashmap.insert_given (thread_p, xid, *xcache_entry);\n",
     f'      tla_trace ("a=Insert thr=%d ent=%p sha=%08x ins=%d", {THR}, (void *) &(*xcache_entry)->xasl_id, (*xcache_entry)->xasl_id.sha1.h[0], (int) inserted);\n')
edit(X, "	  to_be_recompiled = *xcache_entry;\n",
     f'	  tla_trace ("a=TBR thr=%d ent=%p sha=%08x", {THR}, (void *) &to_be_recompiled->xasl_id, to_be_recompiled->xasl_id.sha1.h[0]);\n')
edit(X, "	      /* We marked the entry as recompiled. */\n",
     f'	      tla_trace ("a=Recompiled thr=%d ent=%p sha=%08x cf=%08x", {THR}, (void *) &to_be_recompiled->xasl_id, to_be_recompiled->xasl_id.sha1.h[0], new_cache_flag);\n')
edit(X, """  xcache_log ("marked entry as deleted: \\n\"""",
     f'  tla_trace ("a=Mark thr=%d ent=%p sha=%08x cf=%08x del=%d", {THR}, (void *) &xcache_entry->xasl_id, xcache_entry->xasl_id.sha1.h[0], new_cache_flag, (int) (new_cache_flag == XCACHE_ENTRY_DELETED_BY_ME));\n',
     where="before")
if variant == "head":
    edit(X, "  while (!XCACHE_ATOMIC_CAS_CACHE_FLAG (&xcache_entry->xasl_id, cache_flag, cache_flag + 1));\n",
         f'  tla_trace ("a=WFix thr=%d ent=%p sha=%08x cf=%08x", {THR}, (void *) &xcache_entry->xasl_id, xcache_entry->xasl_id.sha1.h[0], cache_flag + 1);\n')

# ---- query_manager.c: the query's unpack info
Q = "src/query/query_manager.c"
reset = '  if (tla_armed ("CUBRID_TLA_PRUNE_FILE"))\n    {\n      tla_clone_count ().store (0);\n    }\n'
if variant == "head":
    edit(Q, "  query_p->xasl_unpack_info = xasl_buf_info;\n",
         '  tla_trace ("a=SetInfo thr=%d qid=%d info=%p xent=%p sha=%08x", thread_p->index, (int) query_p->query_id, (void *) xasl_buf_info, query_p->xasl_ent != NULL ? (void *) &query_p->xasl_ent->xasl_id : NULL, query_p->xasl_id.sha1.h[0]);\n' + reset)
    edit(Q, "      query_p->xasl_unpack_info = NULL;\n",
         '      tla_trace ("a=Null thr=%d qid=%d", thread_p->index, (int) query_p->query_id);\n')
    edit(Q, "      query_p->xasl_unpack_info = NULL;\n      tla_trace (\"a=Null thr=%d qid=%d\", thread_p->index, (int) query_p->query_id);\n      free_xasl_unpack_info (thread_p, xasl_buf_info);\n",
         '      tla_trace ("a=Free thr=%d qid=%d", thread_p->index, (int) query_p->query_id);\n')
else:
    edit(Q, "  set_xasl_unpack_info_ptr (thread_p, xasl_buf_info);\n",
         '  tla_trace ("a=SetInfo thr=%d qid=%d info=%p xent=%p sha=%08x", thread_p->index, (int) query_p->query_id, (void *) xasl_buf_info, query_p->xasl_ent != NULL ? (void *) &query_p->xasl_ent->xasl_id : NULL, query_p->xasl_id.sha1.h[0]);\n' + reset)
    edit(Q, "      /* free the XASL tree */\n      free_xasl_unpack_info (thread_p, xasl_buf_info);\n",
         '      tla_trace ("a=Free thr=%d qid=%d", thread_p->index, (int) query_p->query_id);\n')

# ---- px_worker_manager.cpp: push, pop, join
P = "src/query/parallel/px_worker_manager.cpp"
edit(P, "    m_active_tasks.fetch_add (1, std::memory_order_release);\n",
     f'    tla_trace ("a=Push thr=%d task=%p", {THR}, (void *) task);\n', where="before")
edit(P, "    m_active_tasks.fetch_sub (1, std::memory_order_release);\n",
     f'    tla_trace ("a=Pop thr=%d", {THR});\n', where="before")
edit(P, "	std::this_thread::yield ();\n      }\n",
     f'    tla_trace ("a=Join thr=%d", {THR});\n')

# ---- stream_to_xasl.c: the thread's unpack info pointer swapped during a func pred unpack
S = "src/query/stream_to_xasl.c"
edit(S, "  unpack_info_p->index_stream = true;\n", scope="\nstx_map_stream_to_func_pred (THREAD_ENTRY", text=
     '#if defined(SERVER_MODE)\n'
     '  tla_trace ("a=Swap thr=%d info=%p orig=%p", thread_p != NULL ? thread_p->index : -1, (void *) unpack_info_p, (void *) unpack_info_p_orig);\n'
     '  if (tla_armed ("CUBRID_TLA_PRUNE_FILE") && thread_p != NULL && thread_p->m_px_orig_thread_entry == thread_p)\n    {\n      tla_read_flag ().store (0);\n      tla_swap_flag ().store (1);\n'
     '      bool tla_got = tla_wait_flag (tla_read_flag (), 1, 3000);\n'
     '      tla_trace ("a=SwapWait thr=%d got=%d", thread_p != NULL ? thread_p->index : -1, (int) tla_got);\n    }\n'
     '#endif\n')
edit(S, "#if defined(SERVER_MODE)\n  set_xasl_unpack_info_ptr (thread_p, unpack_info_p_orig);\n", scope="\nstx_map_stream_to_func_pred (THREAD_ENTRY", text=
     '  tla_swap_flag ().store (0);\n  tla_trace ("a=Restore thr=%d", thread_p != NULL ? thread_p->index : -1);\n')

# ---- partition.c: the expression stream freed after the unpack
edit("src/query/partition.c",
     "				       &pinfo->fp_cache_context);\n  if (error != NO_ERROR)\n    {\n      ASSERT_ERROR ();\n    }\n  pr_clear_value (&val);\n",
     f'  tla_trace ("a=PFree thr=%d", {THR});\n')

# ---- px_scan_task.cpp: worker clone
T = "src/query/parallel/px_scan/px_scan_task.cpp"
hooks = '''    if (tla_armed ("CUBRID_TLA_CLONE_DELAY_FILE"))
      {
	tla_trace ("a=WDelay thr=%d task=%p", thread_ref.index, (void *) this);
	usleep (5000000);
      }
    if (tla_armed ("CUBRID_TLA_PRUNE_FILE") && tla_clone_count ().fetch_add (1) >= 1)
      {
	bool tla_got = tla_wait_flag (tla_swap_flag (), 1, 10000);
	tla_trace ("a=WWaitSwap thr=%d task=%p got=%d", thread_ref.index, (void *) this, (int) tla_got);
      }
'''
edit(T, """    THREAD_ENTRY *main_thread_p = thread_get_main_thread (m_parent_thread_p);
    int err_code = NO_ERROR;

    if (m_uses_xasl_clone)
""", hooks + "\n", where="before")
# put the hooks after the two declarations instead of before them
s = open(os.path.join(root, T)).read()
s = s.replace(hooks + "\n" + """    THREAD_ENTRY *main_thread_p = thread_get_main_thread (m_parent_thread_p);
    int err_code = NO_ERROR;

""", """    THREAD_ENTRY *main_thread_p = thread_get_main_thread (m_parent_thread_p);
    int err_code = NO_ERROR;

""" + hooks + "\n", 1)
open(os.path.join(root, T), "w").write(s)
if variant == "head":
    edit(T, "	err_code = xcache_clone_fixed_entry (&thread_ref, m_query_entry->xasl_ent, &m_xasl_clone);\n",
         '	tla_trace ("a=WClone thr=%d task=%p ent=%p err=%d", thread_ref.index, (void *) this, m_query_entry->xasl_ent != NULL ? (void *) &m_query_entry->xasl_ent->xasl_id : NULL, (int) (err_code != NO_ERROR));\n'
         '	tla_read_flag ().store (1);\n')
    edit(T, "	err_code = stx_map_stream_to_xasl (&thread_ref, &m_xasl_tree, false, m_query_entry->xasl_unpack_info->packed_xasl,\n",
         '	tla_trace ("a=WRead thr=%d task=%p info=%p", thread_ref.index, (void *) this, (void *) m_query_entry->xasl_unpack_info);\n',
         where="before")
else:
    edit(T, "	err_code = xcache_find_xasl_id_for_execute (&thread_ref, &m_query_entry->xasl_id, &m_xasl_cache_entry, &m_xasl_clone);\n",
         '	tla_trace ("a=WClone thr=%d task=%p ent=%p err=%d", thread_ref.index, (void *) this, m_xasl_cache_entry != NULL ? (void *) &m_xasl_cache_entry->xasl_id : NULL, (int) (err_code != NO_ERROR));\n'
         '	tla_read_flag ().store (1);\n')
    edit(T, "	err_code = stx_map_stream_to_xasl (&thread_ref, &m_xasl_tree, false, main_thread_p->xasl_unpack_info_ptr->packed_xasl,\n",
         '	tla_trace ("a=WRead thr=%d task=%p info=%p", thread_ref.index, (void *) this, (void *) main_thread_p->xasl_unpack_info_ptr);\n',
         where="before")
# one-shot clone outcome (both variants share the code after the unpack)
edit(T, "&m_xasl_unpack_info);\n", scope="int task<result_type, ST>::clone_xasl (cubthread::entry &thread_ref)", text=
     '	tla_trace ("a=WCloneOne thr=%d task=%p err=%d", thread_ref.index, (void *) this, (int) (err_code != NO_ERROR));\n'
     '	tla_read_flag ().store (1);\n')
print("instrumented", variant)
