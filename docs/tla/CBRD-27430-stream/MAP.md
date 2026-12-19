# CBRD-27430 stream (#646) — in-process byte-stream transport for folded sessions

Code coordinates are re-grounded on `cas-fold-v2` `7d3b5d5b5a` (2026-12-06, map ticket #664, develop `7ccb5bc867` merge); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[스트림 세션 TLA+ 검증·이식 (#646)](https://github.com/xmilex-git/workspace/issues/646).

Code: fork branch `cas-fold-v2` commit `11848adef9` (worktree `/home/cubrid/dev/cubrid-worktree/cas-fold-v2`); all `file:line` coordinates below are grounded on that commit.

## Relationship to B1b AutoSession and A3/B3 models

- **B1b `AutoSession`** (`docs/tla/CBRD-27430-B1b/AutoSession.tla`): claim C6 allows an AUTO session to yield only when nothing of the connection would be lost (`con_status == CON_STATUS_OUT_TRAN && num_holdable_results == 0 && cas_change_mode == AUTO && !is_xa_prepared () && !csc_has_method_callback_state ()`). This stage strengthens C6 in `driver_session.cpp` (`request_loop`), `cas_dispatch.c`, and `cas_conn_helpers.c` with `!stream_from_is_open () && !stream_from_holds_download () && !hm_has_result_tied_to_tran ()`, and `StreamOwnership.tla` verifies that yield leaves a kept session clean and immediately usable on resume with a fresh `client_id` and `trid` (C2).
- **#726 `ReadAhead`** (`docs/tla/CBRD-27430-readahead`): a stream request is an ordinary request on the wire; the
  session's read-ahead serves the requests of an upload in order whatever their boundaries, and an open stream keeps
  the session from its idle wait (`InTran` there).
- **A3 `FoldBoundary` & B3 `HaGate`**: `StreamBoundary.tla` extends the in-process `enter_server ()` / `exit_server ()` boundary (`abort_tran_on_error`, `modification_is_refused`, `reset_on_commit`) to the 7 byte-stream operations (`xstream_*`), `session_take_stream_session` re-entrancy (H1), and control-channel cancel delivery / `db_set_interrupt (0)` clearing (H2).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | Two concurrent folded sessions isolate client-half stream state (`stream_is_open`, `stream_savepoint`, `stream_downloads*`) in `client_session_context`, never process globals, and client mirror agrees with server slot and handle table at every request boundary. | #646 item 2; A4 per-session `client_session_context`; CBRD-26961 (`a7f220d5d`) |
| C2 | An AUTO session never yields while an upload, download handle, or transaction-tied result set is open (B1b C6 extension); a kept session leaves no open stream slot, download handle, or stale `stream_session_client_id`, so a resumed connection on a fresh `client_id` and `trid` opens streams cleanly. | #646 items 3–4; B1b claims C6–C7 (`docs/tla/CBRD-27430-B1b/MAP.md`) |
| C3 | Download handles and the upload slot are scoped to `(session, client_id, trid)`; transaction/connection end and session teardown (`session_state_uninit` + `csc_teardown` `stream_from_final`) release all server objects and the client download array with zero leaks. | #646 items 1–3; CBRD-26961 (`stream_handle.cpp`, `session.c`, `boot_cl.c:1779`) |
| C4 | While an upload is open, `COMMIT` and savepoint rollback never commit (refused or converted to rollback), and `qmgr_execute_query` strips `TRAN_AUTO_COMMIT \| EXECUTE_QUERY_WITH_COMMIT`. | CBRD-26961 (`transaction_cl.c:324,1274`, `network_interface_cl.c:8212`, `cas_execute.c:1894`) |
| C5 | On a read-only broker or standby (`modification_is_refused`), upload `INIT`/`SEND_DATA`/`END` are refused with `ER_DB_NO_MODIFICATIONS`, unilaterally abort server+client state, and set `reset_on_commit`; `ABORT` and downloads are not refused by the write gate. | #646 item 1; B3 ADR 0063; CBRD-26961 (`network_sr.c:729-759`) |
| C6 | Deadlock victim and same-thread re-entrant abort inside an upload call never self-wait on `stream_cond`, never UAF or double-abort/double-free a live `stream_session`, and report `ER_LK_UNILATERALLY_ABORTED` with both halves rolled back. | #646 item 5; A3 claim C2; CBRD-26961 (`session_take_stream_session`, `abort_tran_on_error`) |
| C7 | A cancel arriving during an open upload survives into `SEND_DATA`/`END` (`cas_dispatch.c:578` skips `db_set_interrupt (0)`) and is cleared by `ABORT`; a late cancel arriving with no upload open is cleared by `db_set_interrupt (0)` in `SERVER_MODE` so it never kills the next request. | #646 item 6; `adoption.cpp:1544`, `cas_dispatch.c:578`, `locator_cl.c:193` |
| C8 | Download auto-commit waits while any download, tied result set, or upload remains; giving up a non-unit-of-work upload restores `CON_STATUS_OUT_TRAN` iff no download or tied result set remains. | #646 item 4; CBRD-26961 (`cas_execute.c` `ux_stream_settle_*`, `ux_stream_status_to_restore`) |

## Refinement map (model -> code)

Coordinates grounded on engine commit `11848adef9` (`cas-fold-v2`).

### StreamOwnership

| Model | Code | One step because |
|---|---|---|
| `Begin(s)` | `driver_session.cpp:driver_session_run` (`css_make_conn`, `db_restart_ex`, `session.c:374-385` `session_state_init` -> `stream_handles_p->reopen`) | fresh session + socketless conn (`css_get_next_client_id`) not yet reachable by another thread |
| `UploadOpen(s, uow, ac)` | `cas_execute.c:12460` `ux_stream_init` -> `network_interface_cl.c:13486` `stream_from_init` -> `network_interface_sr.cpp:15037` `xstream_from_init` (`session.c:3674` `session_reserve_stream_slot`, `stream_session_create`, `session.c:3710` `session_set_stream_session`) | session thread holds its `csc` bracket and `stream_mutex` per slot op |
| `UploadEnd(s, ok)` | `cas_execute.c:12579,11531,11460` `ux_stream_end`/`ux_stream_abort`/`ux_stream_send_data` error -> `network_interface_cl.c:13760,13596,13456` `stream_from_end`/`stream_from_abort`/`stream_from_send_data` -> `network_interface_sr.cpp:15246,14398,14292` `xstream_*` + `ux_stream_settle_given_up` + `ux_stream_status_to_restore` + `ux_auto_commit` | single session thread; server slot cleared under `stream_mutex`, client state in `csc` (`client_session_context.hpp:134-138`) |
| `DownloadOpen(s, h)` | `cas_execute.c:12710` `ux_stream_read_open` -> `network_interface_cl.c:13942` `stream_from_read_open` -> `network_interface_sr.cpp:15423` `xstream_read_open` -> `stream_download_open` (`stream_handle_table::issue`) + `stream_download_add` | `stream_handle_table::m_mutex` on server, `csc` bracket on client |
| `DownloadReadOrRelease(s, h, ac, rel)` | `cas_execute.c:12791,11759` `ux_stream_read`/`ux_stream_release` -> `network_interface_cl.c:14105,13922` `stream_from_read`/`stream_from_release` -> `network_interface_sr.cpp:15510,14676` `xstream_read`/`xstream_release` + `ux_stream_settle_release` + `ux_auto_commit` | `stream_handle_table::m_mutex` on server, `csc` bracket on client |
| `TiedResult(s, on)` | `cas_handle.c:737` `hm_has_result_tied_to_tran` (open/close non-holdable result set) | connection-local `srv_handle_table` |
| `Commit(s)` / `Rollback(s)` | `cas_execute.c:1888` `ux_end_tran` -> `transaction_cl.c:tran_commit`/`tran_abort` -> `network_interface_cl.c:3168,3214,3988` `tran_server_commit`/`tran_server_abort`/`tran_server_partial_abort` -> `session.c:3915,3991` (`session_end_stream_session`, `session_end_tran_streams`) + `network_interface_cl.c:13337` `stream_from_reset` | single session thread; `stream_mutex` / `m_mutex` for server cleanup |
| `Yield(s)` | `driver_session.cpp:522-527` (`request_loop` clean check), `cas_dispatch.c:947-952`, `cas_conn_helpers.c:79-84` + `driver_session.cpp:955-1003` `retire` (`yielded`: `ux_end_session (keep=true)`, `driver_session.cpp:1000` `session_destroy_attached_sessions (client_id)`, `boot_unregister_client`, `css_free_conn`) | clean guard read on own thread; `session_state` pinned by `ref_count >= 1` until `css_free_conn` |
| `Resume(s)` | `driver_session.cpp:driver_session_run` (`css_make_conn`, `session_claim_kept_context`, `csc_activate (kept)`, `boot_resume_client`) | under `session_state::mutex` + `bracket_mutex` |
| `Disconnect(s)` | `driver_session.cpp:955-1023` `retire` (`!yielded`: `ux_end_tran (ROLLBACK)`, `ux_end_session (keep=false)` -> `session_state_uninit` -> `session_stop_attached_threads` + `client_session_context.cpp:232` `csc_teardown` -> `network_interface_cl.c:13357` `stream_from_final`) | `session_state::mutex` + `bracket_mutex` |
| `Expire(s)` | `session.c:1043` `session_remove_expired_sessions` -> `session_state_uninit` -> `session_stop_attached_threads` (`session.c:4192` `handles->clear`) + `csc_retire_and_delete` -> `client_session_context.cpp:232` `csc_teardown` (`stream_from_final`) | `session_state::mutex` + `bracket_mutex` (`ref_count == 0`) |

### StreamBoundary

| Model | Code | One step because |
|---|---|---|
| `EnvReadOnly` | HA standby demotion / `read_only=yes` (`boot_sr.c:2732`, `server_support.c:1722`, `log_impl.h:215` `CHECK_MODIFICATION_NO_RETURN`) | environment flip |
| `EnvCancel` | `adoption.cpp:1544` `handle_cancel` (`logtb_set_tran_index_cancel (NULL, pin.tran_index)`, since 2026-12-19: the interrupt and its cancel mark `tdes->cancel_interrupt`) | atomic `tdes->interrupt` write under `binding_pin`; does not touch `lc_Is_siginterrupt` |
| `Dispatch(o)` | `cas_dispatch.c:580-583` (`if (!ux_stream_is_open ()) db_set_interrupt (0);` -> `locator_cl.c:193-199` `locator_set_sig_interrupt` -> `log_set_interrupt (0)`, which since #727 calls `xlogtb_set_interrupt` in place, no `enter_server`) | single session thread reading request header and clearing `tdes->interrupt` |
| `EnterSrv` | `network_interface_cl.c:13486,13456,13518,13596,13700,13838` `enter_server` + `modification_is_refused` + `session.c:3674,3754` (`session_reserve_stream_slot` / `session_use_stream_session`) | `stream_mutex` acquired/released for slot hold (`stream_user = thread_p`) |
| `NestedAbort` | nested trigger/SP on the same thread hitting deadlock -> `exit_server` -> `abort_tran_on_error` -> `session.c:3915` `session_end_stream_session` -> `session.c:3588-3619` `session_take_stream_session` (`stream_user == taker` -> `stream_abort_pending = true`) | `stream_mutex` |
| `BodyFinish(out)` | `network_interface_sr.cpp:15037-15587` (`stream_check_interrupt`, `stream_session_create`/`receive_chunk`/`finish`/`abort`, `stream_drop_session`, `stream_download_open`/`read`), `network_interface_cl.c:8387` `qmgr_execute_query` (strips `TRAN_AUTO_COMMIT \| EXECUTE_QUERY_WITH_COMMIT` when `stream_from_is_open ()`) | consumer call + `session.c:3744` `session_clear_stream_session` under `stream_mutex` |
| `Unuse` | `session.c:3827-3868` `session_unuse_stream_session` (runs before returning to `exit_server`; aborts+deletes deferred `stream_abort_pending` session once outside `stream_mutex`) | `stream_mutex`, then `abort`+`delete` of unreferenced object |
| `ExitSrv` | `network_interface_cl.c:242` `exit_server` -> `abort_tran_on_error` (`need_to_abort_tran` defence code, `session_end_stream_session`, `tran_server_unilaterally_abort_tran`, `conn->reset_on_commit = true`) | single session thread after `stream_user == NULL` |
| `ClPost` | `network_interface_cl.c:13451` `stream_fold_error` (promotes `er_errid () == ER_LK_UNILATERALLY_ABORTED`, runs `tran_abort_only_client (false)` on `ER_LK_UNILATERALLY_ABORTED` / `ER_DB_NO_MODIFICATIONS`) + client mirror update (`csc->stream_is_open`, `csc->stream_downloads`) | client half (`db_on_server == 0`) inside own `csc` bracket |

## Properties

| Module | Property | Kind | Claim |
|---|---|---|---|
| `StreamOwnership` | `SessionIsolation`, `MirrorSync` | safety | C1 |
| `StreamOwnership` | `CleanYield`, `KeptClean`, `ResumeUsable` | safety | C2 |
| `StreamOwnership` | `HandleScoped`, `SlotScoped`, `NoLeak` | safety | C3 |
| `StreamOwnership` | `NoCommitInUpload` | safety | C4 |
| `StreamOwnership` | `StatusRestoreSafe` | safety | C8 |
| `StreamBoundary` | `NoCommitInUpload` | safety | C4 |
| `StreamBoundary` | `WriteGate`, `AbortReadUnblocked` | safety | C5 |
| `StreamBoundary` | `NoUaf`, `NoSelfWait`, `VictimErrorExact`, `BoundaryMirror` | safety | C6 |
| `StreamBoundary` | `NoLateCancelKill`, `UploadSeesCancel` | safety | C7 |

## Fault model

| Fault | Modeled | Where / why not |
|---|---|---|
| error return | yes | `UploadEnd(ok=FALSE)`, `BodyFinish("err")` on every upload/download/query op |
| interrupt / query cancel | yes | `EnvCancel` at any idle point (with or without open upload); `BodyFinish("intr")` |
| lock timeout, deadlock victim | yes | `BodyFinish("deadlock")`, `NestedAbort` (same-thread nested deadlock) |
| conditional latch failure | not applicable | transport acquires no page latches |
| OOM | partial | download array OOM in `stream_from_read_open` calls `stream_from_release` before returning (same as CS_MODE); `session_get_stream_handles` OOM returns `ER_OUT_OF_VIRTUAL_MEMORY` before issuing any handle |
| crash / `kill -9` | not applicable | stream sessions and download handles are memory-only; server restart clears all |
| spurious wakeup | not applicable | folded sessions run sequentially on one thread; `session_take_stream_session` loops `while` under `stream_mutex` |
| concurrent DML / vacuum | not applicable | `xstream_read_open` calls `logtb_get_mvcc_snapshot` inside `enter_server` (A3 `FoldBoundary` C1) |
| checkpoint / page flush | not applicable | no page pins held across transport steps |
| HA standby / read-only | yes | `EnvReadOnly` flips `modAllowed` off at any idle point (including mid-upload) |
| nested statement (SP/trigger SQL) | yes | `NestedAbort` models a nested trigger/SP hitting deadlock inside `receive_chunk`/`finish` on the same thread |

## Mutants

| Module | cfg | `Mutant` | Removes | Violates | Claim |
|---|---|---|---|---|---|
| `StreamOwnership` | `mutant-shared-cl-state` | `shared_cl_state` | per-session `csc` ownership (leaves static globals under `SERVER_MODE`) | `SessionIsolation` | C1 |
| `StreamOwnership` | `mutant-yield-with-upload` | `yield_with_upload` | `!stream_from_is_open ()` (+ `con_status` check, P74) at yield gate | `CleanYield` | C2 |
| `StreamOwnership` | `mutant-yield-with-download` | `yield_with_download` | `!stream_from_holds_download ()` (+ `con_status` check, P74) at yield gate | `CleanYield` | C2 |
| `StreamOwnership` | `mutant-yield-with-tied-res` | `yield_with_tied_res` | `!hm_has_result_tied_to_tran ()` (+ `con_status` check, P74) at yield gate | `CleanYield` | C2 |
| `StreamOwnership` | `mutant-no-end-client-yield` | `no_end_client_on_yield` | `session_destroy_attached_sessions (client_id)` on closing connection after dirty yield | `ResumeUsable` | C2 |
| `StreamOwnership` | `mutant-no-end-tran-handles` | `no_end_tran_handles` | `handles->end_tran` in `session_end_tran_streams` | `HandleScoped` | C3 |
| `StreamOwnership` | `mutant-no-teardown-free` | `no_teardown_free` | `stream_from_final ()` in `csc_teardown ()` | `NoLeak` | C3 |
| `StreamOwnership` | `mutant-restore-with-dl` | `restore_with_dl` | both `cas_execute.c:12750` (`stream_Status_before_upload = IN_TRAN` on `READ_OPEN`) and `cas_execute.c:12369` (`ux_stream_status_to_restore` download check) (P74) | `StatusRestoreSafe` | C8 |
| `StreamOwnership` | `mutant-no-status-restore` | `no_status_restore` | `ux_stream_status_to_restore ()` restoring `OUT_TRAN` on non-UOW upload give-up | `StatusRestoreSafe` | C8 |
| `StreamBoundary` | `mutant-reentrant-take-frees` | `reentrant_take_frees` | H1 fix (`stream_abort_pending`): pre-fix `session_take_stream_session` frees live `stream_session` under outer stack | `NoUaf` | C6 |
| `StreamBoundary` | `mutant-wait-self` | `wait_self` | `stream_user != taker` guard in `session_take_stream_session` | `NoSelfWait` | C6 |
| `StreamBoundary` | `mutant-unuse-after-exit` | `unuse_after_exit` | calling `session_unuse_stream_session` before `exit_server` | `NoSelfWait` | C6 |
| `StreamBoundary` | `mutant-no-client-abort` | `no_client_abort` | `tran_abort_only_client` on `ER_LK_UNILATERALLY_ABORTED` / `ER_DB_NO_MODIFICATIONS` | `BoundaryMirror` | C5, C6 |
| `StreamBoundary` | `mutant-no-write-gate` | `no_write_gate` | `modification_is_refused` on upload `INIT`/`SEND_DATA`/`END` | `WriteGate` | C5 |
| `StreamBoundary` | `mutant-gate-abort` | `gate_abort` | exempting `ABORT` from `CHECK_DB_MODIFICATION` | `AbortReadUnblocked` | C5 |
| `StreamBoundary` | `mutant-gate-read` | `gate_read` | exempting downloads from `CHECK_DB_MODIFICATION` | `AbortReadUnblocked` | C5 |
| `StreamBoundary` | `mutant-sigintr-gate` | `sigintr_gate` | H2 fix: pre-fix `locator_set_sig_interrupt (0)` gating on `lc_Is_siginterrupt != 0` in `SERVER_MODE` | `NoLateCancelKill` | C7 |
| `StreamBoundary` | `mutant-clear-in-upload` | `clear_in_upload` | `!ux_stream_is_open ()` guard before `db_set_interrupt (0)` in `cas_dispatch.c:578` | `UploadSeesCancel` | C7 |
| `StreamBoundary` | `mutant-query-commits` | `query_commits` | stripping `EXECUTE_QUERY_WITH_COMMIT` in `qmgr_execute_query` (`SERVER_MODE`) while upload is open | `NoCommitInUpload` | C4 |

Removed mutants (2026-12-11, map ticket #703; the user's rule for a mutant that other code hides: it leaves the
model, and the places that keep the claim together are named):

- `commit_in_upload` (`StreamOwnership`, `NoCommitInUpload`): a commit inside an open upload is refused three times,
  `cas_execute.c:1898` (`ux_end_tran` turns it into a rollback), `transaction_cl.c:324` (`tran_commit`) and
  `network_interface_sr.cpp:193` (`stran_server_commit_internal`). With the first two removed the server still
  refuses, so a build with the model's defect does not commit. `NoCommitInUpload` stays an invariant of the correct
  model; C4 keeps the mutant `query_commits` of `StreamBoundary`.
- `drop_unilat_code` (`StreamBoundary`, `VictimErrorExact`): with the promotion removed from `stream_fold_error`
  the reply still names the victim's error, because the CAS builds it from the thread's error; what the promotion
  decides is the client half's rollback, which `mutant-no-client-abort` removes and catches (`BoundaryMirror`).
  `VictimErrorExact` stays an invariant of the correct model; C6 keeps its other mutants.

## Witnesses

| Module | cfg | Outcome |
|---|---|---|
| `StreamOwnership` | `witness-resumed-stream` | a resumed connection (`cid > 1`) opens and completes an upload or download |
| `StreamOwnership` | `witness-expired-freed` | a kept session with an allocated `stream_downloads` buffer expires and `csc_teardown` frees it |
| `StreamOwnership` | `witness-rel-deferred` | releasing the last download during an open upload defers commit (`casRelAC`), then upload give-up rolls it back |
| `StreamOwnership` | `witness-gave-up-out` | giving up a non-UOW upload restores `CON_STATUS_OUT_TRAN` |
| `StreamOwnership` | `witness-both-active` | two concurrent sessions simultaneously hold an upload and a download |
| `StreamBoundary` | `witness-nested-abort` | a same-thread nested deadlock inside `receive_chunk`/`finish` defers via `stream_abort_pending` and frees cleanly once |
| `StreamBoundary` | `witness-deadlock` | a deadlock victim inside a stream call rolls back both server and client cleanly |
| `StreamBoundary` | `witness-ro-mid-stream` | standby/RO mid-stream refuses `SEND_DATA`/`END` or allows `ABORT` |
| `StreamBoundary` | `witness-cancel-hit` | cancel arriving during an open upload kills the next `SEND_DATA`/`END` with `ER_INTERRUPTED` |
| `StreamBoundary` | `witness-late-cleared` | late cancel arriving with no upload open is cleared by `db_set_interrupt (0)` |
| `StreamBoundary` | `witness-cancel-abort` | cancel arriving during an open upload is cleared by `ABORT` |

## Counterexamples (correct variant) and their classification

- First Apalache runs on `StreamBoundary`: four CTIs from unreachable pre-states (`clUp = TRUE` with `abortCnt = 1`, `pc = "dispatched"` with `upCancel /\ ~clUp`, `pc = "unusing"` with `er = "ro"` or `srvPend /\ ~victim`, `pc = "in_srv"` with `victim /\ ~srvPend`, `srvUp /\ abortCnt = 1`). All were IndInv weaknesses; strengthened `WellFormed` without changing the spec.

## Findings

- **H1 (pre-fix `session.c:3591-3620`, `session_take_stream_session`)**: when `state_p->stream_user == taker`, the existing code skips the `stream_cond` wait AND immediately removes `stream_session_p` so `session_end_stream_session` / `session_end_tran_streams` calls `abort ()` and `delete` while the outer `stream_receive` / `stream_finish` frame on the same thread still holds `stream_session *session` and later calls `stream_drop_session` (UAF + double-free). Captured by `StreamBoundary.mutant-reentrant-take-frees` (violates `NoUaf`); fixed by `stream_abort_pending` deferred teardown in `session_unuse_stream_session`.
- **H2 (pre-fix `locator_cl.c:193-201`, `locator_set_sig_interrupt`)**: in `SERVER_MODE`, `adoption.cpp:1544` (`handle_cancel`) sets `tdes->interrupt` directly without setting `lc_Is_siginterrupt`, so `cas_dispatch.c:580` `db_set_interrupt (0)` is a no-op and a late cancel stays armed and kills the next request / new stream. Captured by `StreamBoundary.mutant-sigintr-gate` (violates `NoLateCancelKill`); fixed by calling `log_set_interrupt (set)` unconditionally under `SERVER_MODE`. Since 2026-12-19 (#662, B5 claim C5) `log_set_interrupt (0)` clears only an interrupt with the cancel's mark (`logtb_clear_tran_index_cancel`), so a KILL QUERY of another transaction stays; every `EnvCancel` is a cancel and is cleared as before, and `sigintr_gate` is the same gate on the new lines.
- **P1 (model, 2026-12-11, map ticket #703)**: `DownloadReadOrRelease` left the released handle to the transaction end's cleanup (`CloseTranH`) on its auto-commit branch, where the code closes it in the release itself (`xstream_release`) before the commit. With `no_end_tran_handles` the model kept a handle the code never keeps, so the mutant's path could not be followed by a build with the defect. The model now closes the handle in the step; the mutant's counterexample is a download left open at an explicit commit. No claim changes.

## Dead expressions

| Line | Expression | Why TLC never evaluates it in the pass cfgs |
|---|---|---|
| StreamBoundary.tla:222 | `badSelfWait' = TRUE` in `NestedAbort` | mutant-only branch (`wait_self`); `mutant-wait-self` fires it |
| StreamBoundary.tla:223 | `UNCHANGED` of `wait_self` branch in `NestedAbort` | mutant-only branch (`wait_self`) |
| StreamBoundary.tla:231 | `srvUp' = FALSE` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`, H1); `mutant-reentrant-take-frees` fires it |
| StreamBoundary.tla:232 | `upObj' = "freed"` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:233 | `abortCnt' = abortCnt + 1` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:234 | `badUaf'` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:235 | `srvDl' = FALSE` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:236 | `victim' = TRUE` in `NestedAbort` | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:237 | `UNCHANGED` of `reentrant_take_frees` branch | mutant-only branch (`reentrant_take_frees`) |
| StreamBoundary.tla:359 | `badSelfWait' = TRUE` in `ExitSrv` | mutant-only branch (`unuse_after_exit`: `hitWhileHeld` when `exit_server` runs with `srvUser = TRUE`); `mutant-unuse-after-exit` fires it |
| StreamBoundary.tla:360 | `srvUp' = FALSE` in `ExitSrv` (`hitWhileHeld`) | mutant-only branch (`unuse_after_exit`) |
| StreamBoundary.tla:361 | `srvUser' = FALSE` in `ExitSrv` (`hitWhileHeld`) | mutant-only branch (`unuse_after_exit`) |
| StreamBoundary.tla:362 | `srvPend' = FALSE` in `ExitSrv` (`hitWhileHeld`) | mutant-only branch (`unuse_after_exit`) |
| StreamBoundary.tla:363 | `upObj' = "none"` in `ExitSrv` (`hitWhileHeld`) | mutant-only branch (`unuse_after_exit`) |
| StreamOwnership.tla:180 | `badResume'` in `UploadOpen` (`IF srvUp[s]`) | mutant-only branch (`no_end_client_on_yield` / `shared_cl_state`): under `Mutant = "none"`, `MirrorSync` implies `~clUp[s] => ~srvUp[s]` |
| StreamOwnership.tla:181 | `UNCHANGED` in `UploadOpen` (`IF srvUp[s]`) | mutant-only branch (same as above) |
| StreamOwnership.tla:296 | `UNCHANGED <<hSess, hCid, hTrid>>` in `DownloadReadOrRelease` (`~resolved`) | mutant-only branch (`shared_cl_state`): under `Mutant = "none"`, `MirrorSync` + `HandleScoped` imply every `h \in clDl[s]` resolves |
| StreamOwnership.tla:398 | `clUp'` in `Yield` (`~dropClient`) | mutant-only branch (`no_end_client_on_yield`); `mutant-no-end-client-yield` fires it |
| StreamOwnership.tla:399 | `clDl'` in `Yield` (`~dropClient`) | mutant-only branch (`no_end_client_on_yield`) |
| StreamOwnership.tla:400 | `UNCHANGED` in `Yield` (`~dropClient`) | mutant-only branch (`no_end_client_on_yield`) |

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_stream_ownership_paths.cpp` and `test_stream_boundary_paths.cpp` of the engine fork drive
the code along the paths of this directory (cubrid-unit-test `TLA-PATHS.md`, map ticket
[#703](https://github.com/xmilex-git/workspace/issues/703)); the path files are
`unit_tests/tla_paths/CBRD-27430-stream/*.path`. The server is booted in-process on a database of the test's own
(with `cas_server_speaker_boot_init`, the CAS part of the server's boot). A session thread serves the requests the
test writes on a socket pair with `cas_process_request ()` (`cas_dispatch.c`), the frame of a session thread's
request loop: the interrupt clear, the status note and restore, the auto commit and the yield check run as the code
has them. The streams are of kinds the test registers (kinds 1 to 3; the tree's only consumer is the debug echo,
which a release build does not have). Every step of both models runs in the server process. Engine `d6dc2658d7`.

### StreamOwnership

| Step | In the path test |
|---|---|
| `Begin` | the calls of `driver_session_run` for a new connection, in its order: `new client_session_context`, `csc_activate`, `css_make_conn (INVALID_SOCKET)`, `cas_server_session_slot_begin`, `db_restart_ex`, `session_adopt_client_context`, `ux_get_default_setting`, the net buffer and `req_info` of `request_loop`. The socket, the broker's handoff and the registry are not there: marks (fold items `test_fold_stream_upload`, `test_fold_stream_download`, `test_fold_stream_sessions`, `test_fold_stream_kept_session`, `test_fold_keep_connection_resume_key` run them through a broker) |
| `UploadOpen (uow, ac)` | request `STREAM_INIT` (kind 1, or kind 2 whose END finishes its statement; flag `AUTO_COMMIT`) |
| `UploadEnd (ok)` | request `STREAM_END` or `STREAM_ABORT`: the one whose outcome in the model is the step's (`wRelDeferred`, `wGaveUpOut`, `badStranded` change only with an ABORT) |
| `DownloadOpen`, `DownloadReadOrRelease` | requests `STREAM_READ_OPEN` (kind 3), `STREAM_READ` or `STREAM_RELEASE` (with its auto-commit argument) |
| `Commit`, `Rollback` | request `END_TRAN` |
| `Yield` | a request served with `as_info->reset_flag` set: the frame returns `FN_KEEP_SESS` when the connection holds nothing (`cas_dispatch.c` reset check), then the calls of `driver_session_run`'s retire for a yielded connection. `request_loop`'s own check before `registry_auto_ready` is a mark |
| `Resume` | `session_claim_kept_context`, `csc_activate (kept)`, `boot_resume_client` (through `bridge_ux_resume_client`: the credential's strings must be the library's) |
| `Disconnect` | the calls of the retire for a connection that is not yielded (`ux_end_tran (ROLLBACK)`, `ux_end_session`, `ux_stream_reset`, ...) |
| `Expire` | a round of `session_remove_expired_sessions` through its bridge, with `CUBRID_UNIT_TEST_SESSION_STATE_TIMEOUT=1` |
| `TiedResult` | in no path |

The session of a step is the one whose state the step changes (the path's keys name its other arguments too).
Compared after every step, per running session: `clUp`, `clDl` (empty or not), `inTran` (`as_info->con_status`,
from the connection's first request on: a new connection is marked in a transaction until then), `casDefAC`,
`casRelAC`, `casBeforeUp` (`bridge_ux_stream_state`), `srvUp` and the number of the session's handles
(`bridge_session_stream_peek`), whether the step ended the transaction (`trid`), and over all sessions `clDlBuf`
(`bridge_stream_download_lists`). Not compared: `cid`, `cgen`, `hCid`, `hTrid`, `srvUpCid`, `srvUpTrid`, `srvUow`,
`hTblClosed`, the ghosts.

| cfg | ctest item | Note |
|---|---|---|
| 5 `witness-*` | `tla_StreamOwnership.witness-<name>` and `_mc` | followed to the end |
| `mutant-no-status-restore`, `-restore-with-dl`, `-no-teardown-free`, `-shared-cl-state`, `-yield-with-upload`, `-yield-with-download`, `-yield-with-tied-res`, `-no-end-tran-handles` | `tla_StreamOwnership.mutant-<name>` and `_mc` | left by the code; on the build with their patch they follow their path to the end (`tools/tla/mutant-paths` `RESULT: OK`, 8 of 8, 2026-12-11). The yield patches drop the condition of the model's mutant and the status check from the reset check of `cas_dispatch.c`. `mutant-no-end-tran-handles` is the path of the corrected model (Findings P1) |
| `mutant-commit-in-upload` | removed from the model (2026-12-11) | see "Removed mutants" under Mutants |
| `mutant-no-end-client-yield` | none | the defect is the order of the retire's own calls, which the path test makes itself (orchestrator 2026-12-11). The code that keeps it: `driver_session.cpp:1025-1032`, `session_destroy_attached_sessions ()` before the client is unregistered, for a yielded connection too. Probe 2026-12-11 (engine `b9cac9668d`, optdebug unit build): with that call skipped for a yielded connection the whole `fold` and `tla` labels pass, 733 of 733 (patch and log in `.git_ignored_dir/patches/ws703-probes/` (patches only)). No test keeps it: a connection that holds a stream is not yielded (the reset check), so the call has nothing to drop on a yield unless that check fails too (handed to #662) |
| `witness-trace-auto-expire`, `-concurrent-dl`, `-multi` | `tla_StreamOwnershipTrace.witness-trace-<run>` and `_mc` | generated without `-difftrace` from a scratch copy; a read that changes nothing is of a session that holds a download |
| `reject-commit-in-upload`, `-restore-with-dl`, `-yield-with-dl` | none | `tools/tla/tla2path --reject` finds no run that is theirs plus one event |
| `StreamOwnership` (base), `scale-nh3`, `apalache-indinv`, `apalache-indinv3` | none | not paths |

### StreamBoundary

| Step | In the path test |
|---|---|
| `Dispatch (o)` | the request written and served up to the client call: parked at `stream.call` (before `enter_server` in `stream_from_init` / `_send_data` / `_end` / `_abort`). An open whose body fails carries its first chunk |
| `EnterSrv` | parked at `stream.in_srv` (after `session_reserve_stream_slot` / `session_use_stream_session` took the slot), or at `stream.exiting` when the modification gate refuses |
| `NestedAbort` | the upload's chunk parks at `stream.body` (the test's consumer), where the same thread runs `session_end_stream_session ()`, what `abort_tran_on_error` does for a nested victim |
| `BodyFinish (out)` | parked at `stream.unusing` (start of `session_unuse_stream_session`); `deadlock` is the test's consumer failing with `ER_LK_UNILATERALLY_ABORTED` set, `intr` the code's own `stream_check_interrupt` |
| `Unuse`, `ExitSrv`, `ClPost` | parked at `stream.exiting` (before `exit_server`), `stream.cl_post` (start of `stream_fold_error`), then the request's return and its reply |
| `EnvCancel`, `EnvReadOnly` | the test's thread: `logtb_set_tran_index_cancel ()` (what `handle_cancel` calls); `tdes->disable_modifications` of the session's transaction (what `CHECK_MODIFICATION_NO_RETURN` reads) |
| `dl_open`, `dl_read` requests | no site: served to their end at `Dispatch`; their other steps are marks, and the request's outcome is compared where the model has it |

Compared after every step: where the thread is (`pc`), `srvUp`, `srvUser`, `srvPend` (`bridge_session_stream_peek`;
an open's slot counts as `srvUp` from its reservation), `tdesIntr`, and between two requests `clUp`, `clDl` and the
error the reply names (`er`). Not compared: `upObj`, `stackRef`, `abortCnt`, `victim`, `resetOnCommit`, `srvDl`,
`lcSigIntr`, `lateCancel`, `upCancel`, the ghosts.

| cfg | ctest item | Note |
|---|---|---|
| 6 `witness-*` | `tla_StreamBoundary.witness-<name>` and `_mc` | followed to the end |
| `mutant-clear-in-upload`, `-gate-abort`, `-gate-read`, `-no-client-abort`, `-no-write-gate`, `-reentrant-take-frees`, `-sigintr-gate` | `tla_StreamBoundary.mutant-<name>` and `_mc` | left by the code; on the build with their patch they follow their path to the end |
| `mutant-wait-self`, `mutant-unuse-after-exit` | same | left by the code; on the build with their patch the thread waits for the slot it holds and the item ends in ctest's timeout |
| all 9 | | `tools/tla/mutant-paths` over the directory: 9 of 9 failed on their own build (2026-12-11) |
| `mutant-drop-unilat-code` | removed from the model (2026-12-11) | see "Removed mutants" under Mutants |
| `mutant-query-commits` | none | a query with a commit flag inside an open upload is a direct call of the client library the request frame does not admit (`ux_stream_admits_request`): no driver step |
| `witness-trace-cancel-h2`, `witness-trace-ro-gate` | `tla_StreamBoundaryTrace.witness-trace-<run>` and `_mc` | generated without `-difftrace` from a scratch copy |
| `reject-late-cancel-kills`, `reject-ro-allows-init` | none | `tools/tla/tla2path --reject` finds no run that is theirs plus one event |
| `StreamBoundary` (base), `scale-6`, `apalache-indinv` | none | not paths |

## Bounds

- `StreamOwnership`: main `NS = 2, NH = 2, MaxConn = 2, MaxTr = 3`; scale `StreamOwnership.scale-nh3` (`NS = 2, NH = 3, MaxConn = 2, MaxTr = 2`); Apalache `IndInv` checked for `CInit` (`NS = 2, NH = 2, MaxConn = 2, MaxTr = 3`) and `CInit3` (`NS = 3, NH = 3, MaxConn = 2, MaxTr = 3`).
- `StreamBoundary`: main `MaxReq = 4`; scale `StreamBoundary.scale-6` (`MaxReq = 6`); Apalache `IndInv` checked for every `MaxReq \in Nat` (`>= 1`).

## Trace validation

Instrumented build: scratch worktree of `11848adef9` (`cas-fold-v2-tla-stream`), optdebug, `libcubrid.so.11.5` sha256 `00aabd09e7850f380f66b42c5148e3672f8a157920659e82b655605f6bc91dbe`; add-only instrumentation `tools/fold-v2/harness/stream/instrument.py` (101 lines added, 0 lines removed; `tools/fold-v2/harness/stream/instrumented.diff`), runner `tools/fold-v2/harness/stream/record_traces.sh` + `probe_trace_scenarios.py`, converter `tools/fold-v2/harness/stream/events_stream.py`. Raw logs stored in `docs/tla/CBRD-27430-stream/traces/`.

| Module | cfg | Run | Events | Verdict |
|---|---|---|---|---|
| `StreamOwnershipTrace` | `witness-trace-multi` | two concurrent folded sessions interleaving uploads, downloads, abort, end, read, release, disconnect | 13 | accepted (14/14 states) |
| `StreamOwnershipTrace` | `witness-trace-concurrent-dl` | upload give-up restoring `OUT_TRAN`, upload+download keeping `IN_TRAN` until release auto-commit, rollback dropping 2 handles, `COMMIT` inside upload converted to rollback | 13 | accepted (16/14 states, depth 14) |
| `StreamOwnershipTrace` | `witness-trace-auto-expire` | `KEEP_CONNECTION=AUTO` (`MAX_NUM_APPL_SERVER=1`): upload+commit+yield, resume+download+release+commit+yield, resume+upload+commit+yield, `session_state_timeout=60` expiry freeing `stream_downloads` (`hadBuf=1`) | 22 | accepted (23/23 states) |
| `StreamOwnershipTrace` | `reject-yield-with-dl` | `TraceAutoExpire` mutated to drop download release + commit before 2nd `Yield` | — | refused at event 10 |
| `StreamOwnershipTrace` | `reject-commit-in-upload` | `TraceConcurrentDl` mutated to change final `Rollback` (commit inside upload) to `Commit` | — | refused at event 12 |
| `StreamOwnershipTrace` | `reject-restore-with-dl` | `TraceConcurrentDl` mutated to flip `UploadEnd` `inTran` from 1 to 0 while download is open | — | refused at event 6 |
| `StreamBoundaryTrace` | `witness-trace-cancel-h2` | upload + V13 `QC` cancel -> `SEND_DATA` `-4`, upload + cancel -> `ABORT` clears cancel, upload+`END` + late `QC` cancel (`~clUp`) -> `Dispatch` `db_set_interrupt (0)` clears interrupt -> next `INIT`+`END` succeeds | 51 | accepted (52/52 states) |
| `StreamBoundaryTrace` | `witness-trace-ro-gate` | `read_only=yes` server (`EnvReadOnly`): `INIT` refused with `-581`, `READ_OPEN` + `READ` allowed | 15 | accepted (16/16 states) |
| `StreamBoundaryTrace` | `reject-late-cancel-kills` | `TraceCancelH2` mutated so post-late-cancel `INIT` hits `BodyFinish("intr")` | — | refused at event 42 |
| `StreamBoundaryTrace` | `reject-ro-allows-init` | `TraceRoGate` mutated so RO `INIT` enters server with `ro=0` | — | refused at event 3 |

Actions not exercised by a live run: `NestedAbort` (requires a consumer whose `receive_chunk`/`finish` invokes nested SQL/trigger that deadlocks on the same thread; debug echo performs no SQL; covered by `StreamBoundary.witness-nested-abort` and `mutant-reentrant-take-frees`), `BodyFinish("deadlock")` (debug echo takes no row locks; covered by `StreamBoundary.witness-deadlock` and `mutant-no-client-abort`/`mutant-drop-unilat-code`), `TiedResult` (covered by `StreamOwnership.mutant-yield-with-tied-res`), and `qmgr_execute_query` inside an open upload (no SQL-opened stream consumer is landed yet; covered by `StreamBoundary.mutant-query-commits`).

## Result

2026-12-16 (#727, `Dispatch`'s clear is `xlogtb_set_interrupt` called in place; spec unchanged), `tools/tla/tla-check --final docs/tla/CBRD-27430-stream`: **`RESULT: OK`**, 47 cfgs PASS, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-stream-20261216-201141-2831768`: `StreamBoundary` 9,786 distinct (depth 30), `StreamOwnership` 443,375 (25), `StreamOwnership.scale-nh3` 195,689 (22), 3 Apalache `IndInv`. Engine fork `cas-fold-v2` `3dd812c5d4` (landed): `mutant-paths` StreamBoundary 9 of 9 killed (`sigintr_gate` included), StreamBoundary path items 30 of 30 pass, `witness-late-cleared` and its `_mc` among them.

2026-11-30, `tools/tla/tla-check --workers 8 docs/tla/CBRD-27430-stream`: **`RESULT: OK`**, 49 cfgs PASS, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-stream-20261130-152936-2054642` (copy: `.git_ignored_dir/scratch/fold-v2/stream/tla-check-record.out`).

| cfg | Verdict | States (generated / distinct) | Depth / Time |
|---|---|---|---|
| `StreamOwnership` (9 invariants + `IndInv`) | pass | 6,288,266 / 443,375 | depth 25 (42 s) |
| `StreamOwnership.scale-nh3` (`NS=2, NH=3`) | pass | 3,134,498 / 195,689 | depth 22 (26 s) |
| 10 `StreamOwnership.mutant-*` cfgs | each the expected violation | 112 … 11,458 | depth 5 … 12 |
| 5 `StreamOwnership.witness-*` cfgs | each reached | 23 … 16,280 | depth 5 … 11 |
| `StreamOwnership.apalache-indinv` (`CInit`), `apalache-indinv3` (`CInit3`) | pass: `IndInv /\ Next => IndInv'` | Apalache | 24 s, 31 s |
| `StreamBoundary` (10 invariants + `IndInv`) | pass | 14,331 / 9,786 | depth 30 (3 s) |
| `StreamBoundary.scale-6` (`MaxReq=6`) | pass | 56,927 / 36,220 | depth 42 (2 s) |
| 11 `StreamBoundary.mutant-*` cfgs | each the expected violation | 188 … 1,396 | depth 9 … 16 |
| 6 `StreamBoundary.witness-*` cfgs | each reached | 64 … 1,151 | depth 7 … 14 |
| `StreamBoundary.apalache-indinv` (unbounded `MaxReq \in Nat`) | pass: `IndInv /\ Next => IndInv'` | Apalache | 17 s |
| 5 `witness-trace-*` cfgs (3 ownership, 2 boundary) | accepted (all events consumed) | 14, 16, 23, 52, 16 states | depth = events + 1 |
| 5 `reject-*` cfgs (3 ownership, 2 boundary) | refused | 10, 12, 6, 42, 3 states | — |

TLAPS: not requested. Engine: `cas-fold-v2` `11848adef9`; trace build `libcubrid.so.11.5` `00aabd09e785…` (optdebug, scratch worktree removed after the runs). Gate builds (`CI_GCC=host`): optdebug `libcubrid.so.11.5` `3602db3a0008…`, release `d5c67d97a5b1…`.

spec sha256:

```
7596e7067fdab9ec2c80dba24a48e39158f0a4ed12dca3e77d18962eae96b56a  StreamBoundary.tla
d4e8d46a1d90e1e1995e668d85d560147c18d9b2be52a34d9bd1291342f1fdc0  StreamBoundaryTrace.tla
d1a2577ec455134769cd282478a081850c507f93395704dd6d2c7aebd0b96103  StreamBoundaryTraceData.tla
2c0759c4c50e1fd821ee136683f662fc870d4f0f4266646fb6670333ba9aa951  StreamOwnership.tla
2212c76157bcde3a4b8ed9462dbe3c07ea249aaf32bcdafed7d28cfe5f6f5fbc  StreamOwnershipTrace.tla
6f42fa866b01a504bf33a79bee9021ab2f255c1bea7398580bb04aaccb2e7e35  StreamOwnershipTraceData.tla
7cb34dbfee8e7c04541a7a7b64b02f15174a5cc8e569e3f8b1e9f35e66130b9a  StreamBoundary.cfg
0396d704fa9ff79cf0fb69000b793ecf7f2559f59c105082f8ed9611922b9b6e  StreamOwnership.cfg
```

2026-12-11 (after Findings P1), `tools/tla/tla-check --workers 4 docs/tla/CBRD-27430-stream`: **`RESULT: OK`**, 49 cfgs PASS, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-stream-20261211-065555-1227808`. `StreamOwnership.tla` changed (two comment lines and the three handle lines of the release's commit branch); the dead-expression lines of the table above moved by two.

2026-12-11 (after the mutants `commit_in_upload` and `drop_unilat_code` were removed, map ticket #703), `tools/tla/tla-check --workers 4 docs/tla/CBRD-27430-stream`: **`RESULT: OK`**, 47 cfgs PASS, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-stream-20261211-105925-3025294`.

## After the develop merge of map ticket #659 (`cas-fold-v2` `4df8dc8a64`)

- CBRD-28437 gave `stream_from_read_open ()`, `stream_from_read ()` and `stream_from_release ()` a stand-alone half
  (one process-wide handle table, `session_sa_stream_handles ()`). A session's half is unchanged: `SERVER_MODE`
  still goes through `xstream_read_open ()` / `xstream_read ()` / `xstream_release ()` between `enter_server ()` and
  `exit_server ()`, so no step of `StreamBoundary` moves. An execute now leaves a stream open only when the request
  carries `CCI_EXEC_STREAM` (`refuse_stream_client_cannot_carry ()`, `cas_execute.c`); no statement opens a stream
  yet, so no smoke reaches it.
- **`EnvCancel` and the code since workspace #661 (ADR 0079, `cas-fold-v2` `fce42c80e7`).** Between B5 and #661
  `handle_cancel` forwarded a cancel only while the session executed a request, so C7's first half and the witnesses
  `witness-cancel-hit` and `witness-cancel-abort` did not describe the code and `probe_stream_full.py` case 5 failed
  (`case5a QC cancel returned -1019`). Since #661 a session whose last request left an upload open takes the cancel
  between its requests (`adoption.cpp:1544`, `binding->executing || binding->upload_open`), which is `EnvCancel` with
  `clUp`; case 5 runs in the gate chain again (optdebug and memory check; `tools/fold-v2/harness/m661/gate.sh`). With
  no upload open the fold now accepts the cancel and sets no interrupt at an idle point, so `EnvCancel` with `~clUp`
  (`lateCancel`) is a step develop CAS takes and the fold no longer does: the model keeps it as the stronger
  environment, and `NoLateCancelKill` holds for the code a fortiori. The upload-side rule itself (accepted cancel,
  kept across a too-late request, cleared by `ABORT`) is modeled and trace-validated in
  `docs/tla/CBRD-27430-B5/ThinCancel` (claims C3, C4; runs `upload-between`, `upload-abort`, `upload-late`). No spec
  file of this directory changed.
