#!/usr/bin/env python3
# port.py <worktree>: what the fold adds on top of the develop 7ccb5bc867 merge for CBRD-28482 (CAS statement cache)
import sys
W = sys.argv[1]
def sub(path, old, new, count=1):
    p = f'{W}/{path}'; s = open(p).read()
    assert s.count(old) == count, (path, old[:50], s.count(old))
    open(p, 'w').write(s.replace(old, new))

# cas_max_process_size () moves next to restart_is_needed (), which the server library compiles too
sub('src/broker/cas_common_main.c', '''#if !defined(WINDOWS)
/* the size, in KB, past which the CAS restarts (restart_is_needed ()) */
static int
cas_max_process_size (void)
{
#if defined(AIX)
  /* In linux, getsize() returns VSM(55M). but in AIX, getsize() returns vritual meory size for data(900K). so, the
   * size of cub_cas process exceeds 'psize_at_start * 2' very easily. the linux's rule to restart cub_cas is not suit
   * for AIX. In AIX, we use 20M as max_process_size. */
  return (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : 20 * ONE_K;
#else
  return (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : (psize_at_start * 10);
#endif
}
#endif /* !WINDOWS */

''', '')
sub('src/broker/cas_common_main.h', 'extern int restart_is_near (void);\n',
    'extern int restart_is_near (void);\n#if !defined(WINDOWS)\nextern int cas_max_process_size (void);\n#endif\n')
sub('src/broker/cas_conn_helpers.c', '''int
restart_is_needed (void)
''', '''#if !defined(WINDOWS)
/* the size, in KB, past which the CAS restarts (restart_is_needed ()) */
int
cas_max_process_size (void)
{
#if defined(AIX)
  /* In linux, getsize() returns VSM(55M). but in AIX, getsize() returns vritual meory size for data(900K). so, the
   * size of cub_cas process exceeds 'psize_at_start * 2' very easily. the linux's rule to restart cub_cas is not suit
   * for AIX. In AIX, we use 20M as max_process_size. */
  return (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : 20 * ONE_K;
#else
  return (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : (psize_at_start * 10);
#endif
}
#endif /* !WINDOWS */

int
restart_is_needed (void)
''')
sub('src/broker/cas_conn_helpers.c', '''#if defined(AIX)
  /* In linux, getsize() returns VSM(55M). but in AIX, getsize() returns vritual meory size for data(900K). so, the
   * size of cub_cas process exceeds 'psize_at_start * 2' very easily. the linux's rule to restart cub_cas is not suit
   * for AIX. In AIX, we use 20M as max_process_size. */
  max_process_size = (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : 20 * ONE_K;
#else
  max_process_size = (shm_appl->appl_server_max_size > 0) ? shm_appl->appl_server_max_size : (psize_at_start * 10);
#endif

  if (as_info->psize > max_process_size)
    {
      return 1;
    }
  else
    {
      return 0;
    }
#endif /* !WINDOWS */
}
''', '''  max_process_size = cas_max_process_size ();

  if (as_info->psize > max_process_size)
    {
      return 1;
    }
  else
    {
      return 0;
    }
#endif /* !WINDOWS */
}

/* whether the CAS has grown past 80% of the size that restarts it, measured now: as_info->psize lags a second */
int
restart_is_near (void)
{
#if defined(WINDOWS) || defined (SERVER_MODE)
  /* a session of the server never restarts for its size */
  return 0;
#else
  return getsize (getpid ()) > cas_max_process_size () / 5 * 4;
#endif
}
''')

# the request loop of cas.c lives in cas_dispatch.c
sub('src/broker/cas_dispatch.c', '''  fn_ret = (*server_fn) (sock_fd, argc, argv, net_buf, req_info);
  set_hang_check_time ();
''', '''  fn_ret = (*server_fn) (sock_fd, argc, argv, net_buf, req_info);
  set_hang_check_time ();
  if (err_info.err_number == CAS_ER_STMT_POOLING)
    {
      /* a compilation went stale: the ones the statement cache keeps may have too */
      hm_stmt_cache_clear ();
    }
''')

# one store per session thread, freed with the session's handle table
sub('src/broker/cas_handle.c', 'static STMT_CACHE_STORE *stmt_cache_store = NULL;', 'static CAS_TLS STMT_CACHE_STORE *stmt_cache_store = NULL;')
sub('src/broker/cas_handle.c', 'shm_appl->max_cached_stmt_count', 'CAS_SHM_CFG (max_cached_stmt_count)', 2)
sub('src/broker/cas_handle.c', '''      hm_srv_handle_free_all (true);
      FREE_MEM (srv_handle_table);
    }
''', '''      hm_srv_handle_free_all (true);
      FREE_MEM (srv_handle_table);
    }
  /* the thread that owns the store ends with the session */
  delete stmt_cache_store;
  stmt_cache_store = NULL;
''')
sub('src/broker/cas_execute.c', 'as_info->cur_statement_pooling && shm_appl->max_cached_stmt_count > 0', 'as_info->cur_statement_pooling && CAS_SHM_CFG (max_cached_stmt_count) > 0')

# the broker's MAX_CACHED_STMT_COUNT reaches a session with its configuration
sub('src/connection/adoption.hpp', '      std::int32_t max_prepared_stmt_count;\n', '      std::int32_t max_prepared_stmt_count;\n      std::int32_t max_cached_stmt_count;\n')
sub('src/broker/broker_direct.cpp', '    config.max_prepared_stmt_count = shm->max_prepared_stmt_count;\n', '    config.max_prepared_stmt_count = shm->max_prepared_stmt_count;\n    config.max_cached_stmt_count = shm->max_cached_stmt_count;\n')

# the client half's version counter belongs to the session
sub('src/compat/db_vdb.c', 'static CUB_THREAD_LOCAL unsigned int compile_env_version = 0;	/* db_compile_environment_version () */\n',
 '''#if defined (SERVER_MODE)
/* db_compile_environment_version () of the session */
#define compile_env_version (csc_db ()->compile_env_version)
#else
static CUB_THREAD_LOCAL unsigned int compile_env_version = 0;	/* db_compile_environment_version () */
#endif
''')
sub('src/compat/db.h', '  struct db_session *kept_trees = NULL;\n', '  struct db_session *kept_trees = NULL;\n  unsigned int compile_env_version = 0;\n')
sub('cubrid/CMakeLists.txt', '  ${COMPAT_DIR}/db_vdb.c\n', '  ${COMPAT_DIR}/db_vdb.c\n  ${COMPAT_DIR}/db_stmt_cache.cpp\n')
# after this script the declaration of stmt_cache_store moved up to the file's other statics (hm_srv_handle_table_final () uses it)
