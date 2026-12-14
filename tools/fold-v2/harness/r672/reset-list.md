# #672 D12 — what a pooled session thread clears before it takes the next connection

Input: `census-704f54c670.txt` (158 libcubrid TLS symbols that differ at the end of `driver_session_run`, 96 sessions),
end-of-session values from `tlsvals.py`, develop's per-client loop (`origin/develop` `src/broker/cas.c` 829-) and the fold's
session start (`driver_session.cpp`, `cas_server_support.cpp` `cas_server_session_slot_begin`). Re-grounded on the
implementing head before the commit; the optdebug TLS-block check (D12 (2)) catches what this list misses.

Classes: **R** reset in the new reset function (develop sets it per client, the fold's session start does not, or a
fold-only value); **O** overwritten by the fold's session start before any read; **P** develop's CAS process carried it
across clients the same way (parser and client-library state each parse or call re-initialises); **K** a cache kept
with the thread on purpose (allowlist of the optdebug check); **E** released at session end already (value back to its
initial one, or only its bytes beyond a cleared count differ).

| Symbol | Class | Why (code) |
|---|---|---|
| `net_error_flag` | R | `cas_network.c:83`; end value 1, a fresh thread 0; develop resets the network state per client (`cas.c` `net_timeout_set`, the per-client loop) |
| `net_timeout` | R | `cas_network.c:84` initial `NET_DEFAULT_TIMEOUT`, end value -1; develop sets it per client (`cas.c:762`, `:793`, `:1208`) |
| `query_timeout` | R | develop zeroes it per client (`cas.c:825`); the fold's session start does not |
| `errors_in_transaction` | O | `cas_server_support.cpp:333` |
| `con_status_before_check_cas` | O | `cas_server_support.cpp:335` |
| `cas_client_type`, `cas_As_slot` | O | `cas_server_support.cpp:312-332` |
| `stripped_column_name` | O | `cas_server_support.cpp:248` |
| `req_info` | O | `driver_session.cpp:494` memset |
| `cas_session_cfg`, `broker_name`, `database_name`, `cas_Log_user`, `cas_Log_client_ip` | O | session slot begin and login |
| `cas_restore` | O | `ux_restore_session_state` at session start (`driver_session.cpp:966`) clears it after undoing the previous client's parameters, develop's path (`cas_execute.c:1211-1226`) |
| `cas_default_isolation_level`, `cas_db_sys_param` | O | `ux_get_default_setting` (`cas_execute.c:695-711`) at login |
| `stream_Status_before_request` | O | set at every request (`cas_execute.c:12365`) |
| `tran_start_time`, `query_start_time`, `query_sequence_num` | O | set at each transaction and query |
| `cas_log_fd_status`, `sql_log_fd`, `slow_log_fd`, `scratch_log_fd`, `*_filepath`, `log_buffers`, `cas_log_buffer`, `saved_temp_stmt_newline` | E | closed at session end (`cas_log_close`, `cas_slow_log_close`); end values fd -1, `CAS_LOG_FD_NONE` |
| `sql_log_timer` | K | a per-thread `SIGEV_THREAD_ID` timer (`cas_log.c:1521`): kept with the thread, deleted when the thread retires (`cas_log_timer_final`) |
| `_net_buf_size`, `g_msg` | O | `net_buf_init` / each use |
| parser and lexer state (`csql_yy*`, `yy_*`, `parser_*` stacks and defaults, `parser_hint_table`, `g_query_string*`, `packing_heap*`, `xts_*`, `this_parser`, `pwd_info`, ...) — 87 symbols | P | develop's CAS process reused them across clients; each parse saves and sets what it reads (`parser_save_and_set_cannot_cache`, `parser_init_func_vectors`); stacks point to `*_default` arrays of this thread's own TLS |
| `db_Sysprm_generation` | P | compared for equality only against a baseline taken at session start (`cas_execute.c:1270`, `:1322`) |
| `sp_Frames`, `sp_Frames_version`, `sp_Xasl_writes`, `plcsql_nest_level` | P | `sp_Frames` empty and `plcsql_nest_level` 0 at end; `sp_Frames_version` is a counter compared for equality |
| `heap_Classrepr_pins`, `lk_outer_request_states`, `bestspace TLS_cache`, `heap_bsmap_unloaded_cache`, compressor and crypto context pools, `tl_crash_stack`, guard variables, `std::__once_call*`, `qo_plans_*`, `infos_*`, `parallel_scan::*` caches | K | request-worker state: built to outlive a task of one session and serve the next (pins count 0 and depth 0 at end); allocated from the entry's private heap, which the thread keeps (D11) |
| `db_on_server` | O | the session sets it to 0 at its start (`driver_session.cpp`), restored per bracket |
| `ddl_audit_handle` | O | `logddl_init` at session start, `logddl_destroy` at its end |
| `database_passwd` | R | `cas_execute.c` login buffer: `ux_database_shutdown` clears it only for a session that ends without being kept, so a pooled thread would keep the password of a yielded or kept session; the reset clears it (`ux_adopted_password_forget`), found by the optdebug check on the AutoSession path tests |
| `xa_prepare_flag` | R | `cas_xa.c`: set by an XA prepare, cleared only by the next commit or rollback; a session that ends with a prepared transaction left it set, and the next session on the thread would read it at its idle check (`driver_session.cpp` `is_xa_prepared`) and never yield: `unset_xa_prepare_flag` in `driver_session_thread_reset` |
| `err_info` | R | `cas_common_vars.c`: the CAS error of the last failure (a resumed login refused with -1422 leaves it); a CAS process kept it across clients, but the next session on the thread would read another session's error: zeroed in `driver_session_thread_reset` |
| `yytoken_start_line` | O | `csql_lexer.l`: set at the first token of every parse (`yybuffer_pos == 0`) and at every token start before `scanner_support.c` reads it, as `yytoken_start_column` beside it |
| `msg_ptr` | O | `csql_grammar.y`: set to 0 at the start of every statement (`stmt`) before the grammar reads it |
| `load_interrupted` | O | `load_db.c`: set to false at the start of every load the thin tool asks for (`loaddb_server_request`) |
| `filter_ignore_init`, `filter_ignore_errors` | R | `load_object.c`: the ignore list of a load's `--error-control-file` stayed for the thread's next load, which then ignored errors no control file named; `er_filter_reset` at the start of every load (`loaddb_server_request`) makes the next use rebuild the default list |
| `util_Sv_killtran`, `util_Sv_flashback` | R | `util_cs.c`: the session's end (`util_server_session_end`) freed their buffers and left the counts and flags; `util_sv_killtran_forget` and `util_sv_flashback_forget` now put back every field's first value |
| `util_Sv_flashback_summary` | K | `util_cs.c`: a `std::map`, cleared at the session's end; its emptied header points into itself, which differs from the bytes before its first use |
| `yyline_start_pos`, `csql_yynerrs`, `parser_alter_node_saved`, `parser_hvar_stack_default` | O | the csql grammar and lexer set them at the start of every parse or right before they read them (`parser_hvar_stack_default` is the default stack's storage) |
| `csql_Is_interactive`, `csql_Query_trace` | O | `csql.c`: set from the options at every csql run (`csql_body`) |
| `ddl_logging_enabled` | O | `ddl_log.c`: set at every session's admission (`logddl_check_ddl_audit_param`) |
| `ddl_logging_size` | K | `ddl_log.c`: the DDL audit log size read once from the parameter, as a CAS process kept it |
| `tranlist_Sort_column`, `tranlist_Sort_desc` | O | `util_cs.c`: set at every tranlist request |
| `chksum_result_Table_name`, `chksum_schema_Table_name` | O | `checksumdb.c`: set at every checksumdb request |
| `sql_log2_file` | O | `cas_sql_log2.c`: a new name at every session's `sql_log2_init (…, false)` |
| `cas_log_query_plan_file(int)::plan_file_name`, `fn_execute_internal(…)::remap_argv` | O | written before every read (a file name per plan, a bind array per call) |
| `qr_conn_db`, `qr_conn_user`, `qr_hash_db_user`, `qr_conn_has_rules` | O | `query_replace.c`: `qr_init_key` at every session's start clears them before `qr_load_dbuser_has_rules` |
| `cubmem::mmon_stat_id_cache`, `(anonymous namespace)::tde_Cipher_ctx_pool` | K | caches kept with the thread on purpose (stat ids valid for the process; cipher contexts reused) |
| `bridge_acl_check_user` | O | unit builds only (`cas_server_support.cpp`): set at every ACL check |
| `cas_default_lock_timeout`, `cas_default_ansi_quotes`, `cas_default_no_backslash_escapes` | O | `cas_execute.c`: set at every logged-in session's start (`ux_get_default_setting`), as `cas_default_isolation_level` beside them |
| `csql_Is_time_on` | R | thin csql `;time`: develop starts each csql process with it on; `csql_body_reset_thread` sets it back |
| `util_Sv_cwd` | R | `util_server_set_tool` clears the whole buffer before it writes the next tool's directory (writing "" cleared only its first byte) |
| `cas_Log_own`, `stream_Log` | O | `cas_server_session_slot_begin` sets `cas_Log_own`; `ux_stream_log_open` sets every field of `stream_Log` before a read |
| `bridge_lease_next` | O | unit builds only (`cas_server_support.cpp`): set at every session's log begin (`cas_server_session_log_begin`) |
| `csql_Asked_op`, `csql_Asked_handle`, `csql_Asked_path` | O | unit builds only (`cas_csql.cpp`): set at every file operation a thin csql asks its tool for, before `bridge_csql_asked` reads them |
| `util_Sv_cwd`, `util_Sv_umask` | R | a thin tool's working directory: only its first byte is cleared at the end; the reset clears both (a later session must never resolve a relative path in an earlier session's directory) |
| `csql_Row_count`, `csql_Error_code`, `csql_Scratch_text`, `csql_Jmp_buf`, `csql_Server_request_env`, `iq_Jmp_buf` | R | thin csql state with no session-start init in the fold; cleared by the reset |
| adoption.cpp `current_*`, `histogram_*` | E | `registry_session_finished` clears them (`adoption.cpp:1229-1242`) |
| `is_first_request` | O | `cas_server_support.cpp:334` sets it at the session slot's begin; found by the optdebug check (a session that ends before its first request leaves it true) |
