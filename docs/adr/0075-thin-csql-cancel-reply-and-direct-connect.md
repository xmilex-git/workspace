# ADR 0075: Thin csql Cancel Synchronization (`CANCEL_REPLY`) and Local `DIRECT_CONNECT` Policy

Date: 2026-12-02
Status: Accepted; decision 1's "an idle cancel is refused with `-1019`, matching develop CAS" is superseded by ADR 0079 (2026-12-04): a cancel that names the session is accepted, an open upload takes it between its requests, and develop CAS was measured to accept an idle cancel; decision 3 (startup error when `SSL=ON` and `DIRECT_HANDOFF_SSL_DB` is empty) is superseded by ADR 0084 (2026-12-07): SSL connections reach several databases
Ticket: [workspace#636](https://github.com/xmilex-git/workspace/issues/636) (Part of [workspace#618](https://github.com/xmilex-git/workspace/issues/618))
Engine commit: `cas-fold-v2` `6a06b1e675`
TLA+ spec: `docs/tla/CBRD-27430-B5/` (`ThinCancel`, `DirectConnectFd`, `RESULT: OK`)

## Context

Stage B5 folds the `csql` execution and result-rendering body into `cub_server` (`CAS_FC_CSQL_REQUEST = 52`) so CS-mode `csql` becomes a thin client connecting locally over the adoption AF_UNIX socket (`DIRECT_CONNECT = 19`) or remotely over TCP via a `DIRECT_HANDOFF` broker (`db@host`).

Grilling against TLA+ models (`ThinCancel.tla`, `DirectConnectFd.tla`) and prior-stage handover items (`#633`, `#634`, `#635`, `#653`) surfaced four design decisions plus two bugs in the original prototype (`cdb9da11e`) and prior fold code:

1. **Thin csql / broker cancel synchronization and spoofed-cancel return code**: In `cdb9da11e`, `handle_cancel` was fire-and-forget and interrupted idle sessions, and `csql_wire.c` cleared `wire_Awaiting_reply` on partial frames (`CAS_CSQL_CHUNK_MORE`) and did not drain in-flight cancels before the next request. Meanwhile, the broker's `brd_cancel` returned `0` even when the server ignored a spoofed or idle cancel.
2. **Local `DIRECT_CONNECT` session configuration & CAS log slots**: Local thin `csql` sessions do not pass through a broker and therefore have no broker `session_config` or broker log slot directory.
3. **SSL broker without `DIRECT_HANDOFF_SSL_DB`**: With `DIRECT_HANDOFF` always enabled on UNIX brokers, an `SSL=ON` broker with empty `DIRECT_HANDOFF_SSL_DB` cannot route encrypted `db_info` packets.
4. **Unresponsive server sessions and `MAX_NUM_APPL_SERVER`**: Re-confirmed from B4 (`TokenTable`): sessions on a server that does not answer a resync dial stay outside `MAX_NUM_APPL_SERVER` until the next connect or channel failure.
5. **Pre-existing defects fixed in B5**:
   - `master_connector.cpp:459, 714` missing format argument for `ERR_CSS_ERROR_DURING_SERVER_CONNECT`.
   - `driver_session.cpp:1006` missing `css_prepare_shutdown_conn(conn)` before `css_free_conn(conn)`, which leaked `css_Num_current_client` on every adopted/`DIRECT_CONNECT` session and permanently blocked all connections once `max_clients` total sessions had elapsed.

## Decisions

1. **Synchronous `CANCEL_REPLY` and generation-tagged thin cancel drain**:
   - Add `msg_op::CANCEL_REPLY = 20` (`cancel_reply_body { int32_t cancelled; }`) to the adoption control protocol.
   - Track `binding->executing` under `binding->mutex` via `registry_request_begin()` before `(*server_fn)` and `registry_request_end(tm_Tran_index)` (clearing `executing = false` and `logtb_set_tran_index_interrupt(..., false)` under `binding->mutex`) before writing the reply.
   - `handle_cancel` interrupts only when `!closing && tran_index != NULL_TRAN_INDEX && executing && port_ok && sid_ok`, and replies `CANCEL_REPLY { cancelled = 1 | 0 }`.
   - Broker `brd_cancel` uses `channel_request` and returns `-1` (`CAS_ER_QUERY_CANCEL`) when `cancelled == 0` (matching develop CAS semantics on spoofed/idle cancel).
   - Thin `csql` (`csql_wire.c`) extracts `wire_Session_id` from the `PROTOCOL_V13` connect reply, sends `session_ref_body` (local) or 14-byte `"QC"` with `BROKER_SUPPORT_SESSION_CANCEL` + `session_id` (remote), keeps `wire_Active_gen` active across `CAS_CSQL_CHUNK_MORE` partial frames, guards cancel-thread wakeups with a monotonic generation (`wire_Active_gen` / `wire_Cancel_gen`), and drains `wire_Cancel_inflight` before starting the next request or closing `wire_Fd`.
2. **Local `DIRECT_CONNECT` defaults and no CAS log slots**:
   - `default_direct_config()` disables CAS SQL/slow/access logs (`sql_log_mode = 0`, `slow_log_mode = 0`, `access_log = 0`) and sets `session_timeout = -1` (no idle timeout).
   - `driver_session::run` sets `broker_name = "__direct__"`, skips `cas_server_session_log_begin()` (`shm_as_index = -1`, so `var/cas_log_slots/` receives no `__direct__` lock files and `SHOW SESSION STATUS` shows `log_index = 0`, `broker_name = "__direct__"`), and skips `cas_server_acl_check` (replaced by same-uid `SO_PEERCRED` plus `BOOT_CSQL_CLIENT_TYPE` allowlist).
   - `handle_direct_connect` acquires `ch.send_mutex -> m.registry_mutex`, re-checks `!m.stopping && ch.fd >= 0`, transfers `ch.fd = -1` to `m.registry` (`entry.direct = true`) atomically, and never emits `SESSION_END`.
3. **SSL broker `DIRECT_HANDOFF_SSL_DB`**: Keep startup configuration error when `SSL=ON` and `DIRECT_HANDOFF_SSL_DB` is empty.
4. **Unresponsive server sessions**: Keep B4 policy (outside `MAX_NUM_APPL_SERVER` until next connect/resync).

## Consequences

- `ThinCancel` and `DirectConnectFd` models, 11 mutants, 5 witnesses, both Apalache `IndInv` proofs, and 3 recorded runtime traces (plus 4 rejected tampered traces) pass `tla-check` (`RESULT: OK`).
- Legacy `b1a/smoke/probe_direct.py` Case 1 (which sent `"QC"` to an idle session and asserted return code `0`) now observes `-1019` (`CAS_ER_QUERY_CANCEL`) as intended by Decision 1; in-flight cancel (`b1a` Case 2 and `smoke_b5` Cases 4, 6, 7, 8) passes.
- `CBRD-27809` input line-number tracking is preserved across thin `csql` by serializing `csql_Edit_contents` `start_line_no` and `skipped_lines` in `CAS_CSQL_SUB_EXECUTE` `argv[9]` and calling `csql_edit_contents_finalize()` at request end.
- `driver_session.cpp` now pairs `css_prepare_shutdown_conn(conn)` with `css_free_conn(conn)`, eliminating the `css_Num_current_client` leak under sustained session turnover (`repro_entry` 3/3 on optdebug, release, and `use_system_malloc=yes`).
