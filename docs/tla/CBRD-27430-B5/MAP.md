# CBRD-27430 B5 — thin csql cancel and DIRECT_CONNECT fd ownership

Code coordinates are re-grounded on `cas-fold-v2` `7d3b5d5b5a` (2026-12-06, map ticket #664, develop `7ccb5bc867` merge); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[B5 TLA+ 검증·이식 — thin csql 취소와 DIRECT_CONNECT fd 소유권](https://github.com/xmilex-git/workspace/issues/636).
Engine commit grounded: `cas-fold-v2` `6a06b1e675` (`libcubrid.so.11.5`: optdebug `06a2bf126b8c`, release `bfe5d608cf5c`).
`ThinCancel` was extended by ticket
[요청 사이의 열린 업로드 스트림에 대한 취소](https://github.com/xmilex-git/workspace/issues/661) (ADR 0079) at
`cas-fold-v2` `fce42c80e7` (optdebug `f82dddf0d07c`, release `70d75b183dd9`): a cancel reaches a session whose upload is
open between its requests, and a session with nothing to stop accepts a cancel that names it (claims C3, C4,
`Client = "driver"`).
`ThinCancel` was extended again by the
[final gate of CBRD-27430](https://github.com/xmilex-git/workspace/issues/662) (2026-12-19, `cas-fold-v2` on
`b0585f47ba`): another transaction's KILL QUERY (`Kill`) and the mark of the session's own cancel on the
transaction's interrupt (`mark`, `tdes->cancel_interrupt`), claim C5. develop's `cbrd_28681`, `cbrd_28682` and `cbrd_26218` showed the defect: the
fold's request boundaries cleared every interrupt of the session's transaction, so a KILL QUERY sent while the session
waited never reached its next fetch (develop's CAS clears only the interrupt its own cancel signal set,
`locator_set_sig_interrupt`'s `lc_Is_siginterrupt`).

Two standalone models:

- `ThinCancel` — thin csql SIGINT -> semaphore -> cancel thread -> adoption `CANCEL` / `CANCEL_REPLY` -> server session execution & partial frames (`csql_wire.c`, `adoption.cpp`, `cas_dispatch.c`, `cas_csql.cpp`, `broker_direct.cpp`). The same server side (`handle_cancel`, the request bracket) serves a driver whose second connection cancels the upload its first connection runs: constant `Client` picks the thin csql (`"thin"`) or that driver (`"driver"`).
- `DirectConnectFd` — local AF_UNIX `DIRECT_CONNECT` descriptor ownership transfer, registry handoff, `stop()`, and `num_conn` accounting (`adoption.cpp`, `driver_session.cpp`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A thin csql cancel only aborts the request that was awaiting a reply: a cancel arriving after request end never leaves a pending interrupt on an idle session, a delayed cancel from request r1 never aborts request r2, a cancel with a wrong session id never interrupts the session, and partial frames (`CAS_CSQL_CHUNK_MORE`) keep the client awaiting a reply so Ctrl-C can still cancel streaming results. | ticket #636 C1; old `cdb9da11e` `csql_wire.c:1506` shortcut & `1003` partial-frame bug; ADR 0064 (`session_ref_body`); Q1 (`CANCEL_REPLY`) |
| C3 | A cancel that names the session (token, client port, session id) is answered accepted whether or not the session has work to stop — a session with no request running and no upload open accepts it and nothing is interrupted; only a cancel that does not name the session is refused (`-1019`). | ticket #661 Q2 (user 2026-12-04, replaces ADR 0075 decision 1's "idle cancel `-1019`"); ADR 0079; develop CAS run `tools/fold-v2/harness/m661/probe-develop.log` cases E, F, G |
| C4 | A cancel accepted while an upload is open — between the upload's requests, or too late to stop the request that was running — ends the upload: its next `STREAM_SEND_DATA` / `STREAM_END` ends with `ER_INTERRUPTED` and the stream is closed, unless `STREAM_ABORT` ends it first (the abort succeeds and clears the cancel). A request the open upload does not admit (`-1220`) leaves the cancel pending. A session with no request running and no upload open never holds an interrupt. | ticket #661 Q1 (user 2026-12-04); ADR 0079; develop `cas.c` `process_request` (`if (!ux_stream_is_open ()) db_set_interrupt (0)`); develop CAS run cases A–D |
| C5 | Another transaction's KILL QUERY on the session's transaction is not dropped by the session's request boundaries (the request start's `db_set_interrupt (0)`, `csql_execute_statements`' clear, the request end): they clear only the interrupt the session's cancel set, so a KILL QUERY sent while the session waits ends its next request that checks the interrupt with `ER_INTERRUPTED`. Accepted, as with a CAS process: a boundary that clears the session's cancel drops a KILL QUERY pending with it (one flag). | develop `cas.c` `process_request` -> `locator_set_sig_interrupt (0)`, which clears only when `lc_Is_siginterrupt` (the CAS's own `SIGUSR1` cancel) is set; develop TCs `cbrd_28681`, `cbrd_28682`, `cbrd_26218` (KILL QUERY between fetches -> the next fetch `-4`) |
| C2 | A `DIRECT_CONNECT` descriptor has at most one owner (channel before commit, session after commit), is closed once and never shut down after close or OS reuse, `stop()` never frees `manager` while a registration or finisher can touch it, and a direct session never emits `SESSION_END` or leaks `num_conn`. | ticket #636 C2; old `cdb9da11e` `adoption.cpp:1727-1765` transfer-before-reg window; B1a/B4 `adoption.cpp` lifecycle |

## Refinement map (model -> code, `cas-fold-v2` `4df8dc8a64`)

### ThinCancel

| Model variable / action | Code location (`4df8dc8a64`) |
|---|---|
| `awaiting`, `cltReq` | `src/executables/csql_wire.c`: `wire_Active_gen`, `wire_Next_gen` (protected by `wire_Cancel_mutex`) |
| `sem`, `Sigint` | `src/executables/csql_wire.c:csql_wire_cancel` (`1552`) — records `wire_Cancel_gen = gen` and `sem_post(&wire_Cancel_sem)` only when `gen != 0` |
| `SendReq` | `src/executables/csql_wire.c:wire_roundtrip` (`979`) — under `wire_Cancel_mutex`, waits `!wire_Cancel_inflight`, drains `sem_trywait`, sets `wire_Active_gen = wire_Next_gen` |
| `RecvPartial` | `src/executables/csql_wire.c:wire_roundtrip` (`1251`) — on `CAS_CSQL_CHUNK_MORE`, leaves `wire_Active_gen` active and loops to `next_frame:` |
| `RecvFinal` | `src/executables/csql_wire.c:wire_roundtrip` (`1257`) — calls `wire_clear_active_request()` before closing pager / returning |
| `CancelWakeSend`, `CancelWakeDrop`, `CancelSend`, `CancelEof` | `src/executables/csql_wire.c:wire_cancel_send` (`1563`) — verifies `active != 0 && target == active`, sets `wire_Cancel_inflight = true`, sends `session_ref_body` (local) or 14-byte `"QC"` with `BROKER_SUPPORT_SESSION_CANCEL` + `session_id` (remote), reads `CANCEL_REPLY` / 4-byte broker reply, clears `wire_Cancel_inflight = false` and broadcasts `wire_Cancel_cv` |
| `SrvStart` (`SrvStartK(k)`), `srvKind`, `intAtStart` | `src/broker/cas_dispatch.c:cas_process_request` (`751`) -> `cubconn::adoption::registry_request_begin()` (`src/connection/adoption.cpp:567`, sets `binding->executing = true` under `binding->mutex`). The kind is the request's function code against the open upload: `cas_dispatch.c:714-716` runs `fn_stream_refused` (`cas_function.c:2755`) for a request `ux_stream_admits_request ()` refuses (`other`); `data` / `end` are `STREAM_SEND_DATA` / `STREAM_END` (and a FINAL `STREAM_SEND_DATA`), `abort` is `STREAM_ABORT`, `init` is `STREAM_INIT`. Before it, a request that finds no upload open clears the interrupt the session's cancel set (`cas_dispatch.c:646-649`, `db_set_interrupt (0)`; see `mark`). One step because the session thread alone starts its requests. |
| `upOpen` | `binding->upload_open` (`src/connection/adoption.cpp:149`), written only by `registry_request_end ()` under `binding->mutex` from `ux_stream_is_open ()` (`stream_from_is_open ()`, the upload direction; an open download does not count) |
| `DriverCancel` | a driver's `"QC"` with the session id on a second connection -> `src/broker/broker_direct.cpp:brd_cancel` (`1689`) -> adoption `CANCEL`; sent at any moment, so no client-side guard |
| `SrvPartial` | `src/broker/cas_csql.cpp:csql_send_partial` (`239`, called from `csql_capture_write` `275`) |
| `SrvFinishNormal` (`SrvFinishNormalU(u)`), `SrvFinishInterrupted` | `src/broker/cas_dispatch.c:cas_process_request` (`882`, `954`) -> `cubconn::adoption::registry_request_end(tm_Tran_index, ux_stream_is_open ())` (`src/connection/adoption.cpp:577`): under `binding->mutex`, before the reply is written, sets `binding->executing = false`, `binding->upload_open = u` (`582`) and clears the interrupt the session's cancel set unless the upload stays open (`584`; see `mark`). A `data` / `end` request that found the interrupt at its start cannot end normally: `stream_receive ()` and `stream_finish ()` call `stream_check_interrupt ()` before they take the chunk or finish (`src/communication/network_interface_sr.cpp:14988`, `15018`), and the interrupted request drops the stream session and rolls the transaction back (`upOpen' = FALSE`). `abort` (`xstream_abort`, `15309`) and `other` (`fn_stream_refused`) never check it. |
| `mark`, the clears of `SrvStartK` and `SrvFinishNormalU` (2026-12-19) | `tdes->cancel_interrupt` (`src/transaction/log_impl.h`), set after the interrupt by `logtb_set_tran_index_cancel`, which `handle_cancel` calls under `binding->mutex`; `logtb_clear_tran_index_cancel` (`log_tran_table.c`) takes the mark (`ATOMIC_TAS_32`) and clears the interrupt only when it was set. Its callers: `registry_request_end` (no upload stays open, under `binding->mutex`), and the request start's `db_set_interrupt (0)` and `csql_execute_statements`' through `locator_set_sig_interrupt (0)` -> `log_set_interrupt (0)` (`network_interface_cl.c`). The applier's internal sessions clear a stop's interrupt with `xlogtb_set_interrupt (.., 0)` itself (`log_applier.c` `la_run_session_end`, `la_apply_log_file`). |
| `Kill` | another transaction's `KILL QUERY` (or `cubrid killtran` on a query): `xlogtb_kill_or_interrupt_tran` -> `logtb_set_tran_index_interrupt (thread_p, tran_index, true)` (`src/transaction/log_tran_table.c`), at any moment, without the session's mutex: one step because it writes the one flag |
| `SrvHandleCancel` (`SrvHandleCancelM(m)`, `CancelAcked`, `CancelHits`) | `src/connection/adoption.cpp:handle_cancel` (`1520`) — under `binding->mutex`: `!closing && port_ok && sid_ok` answers `CANCEL_REPLY{1}` (`CancelAcked`), and inside it `tran_index != NULL_TRAN_INDEX && (executing \|\| upload_open)` sets the transaction interrupt (`1541`, `CancelHits`); broker `src/broker/broker_direct.cpp:brd_cancel` (`1689`) maps `cancelled == 0` to `CAS_ER_QUERY_CANCEL` (`-1019`). One step because reply and interrupt are decided under the mutex the request bracket takes. |

### DirectConnectFd

| Model variable / action | Code location (`4df8dc8a64`) |
|---|---|
| `Accept(c, f)` | `src/connection/adoption.cpp:accept_thread_run` (`1831`) — checks `!m->stopping`, bounds `m->channels.size()`, inserts `ch` with `ch->fd = fd` |
| `DirectRejectEarly(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1306`) — `SO_PEERCRED`, `BOOT_CSQL_CLIENT_TYPE`, `m.stopping`, `db_name`, `css_increment_num_conn` rejections return `false`; `channel_thread_run` (`1807`) closes `ch->fd` under `ch->send_mutex` |
| `DirectPrep(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1356-1382`) — `css_increment_num_conn`, spawns `session_thread_run` to acquire kernel `gettid()` token while `ch.fd` stays owned by channel |
| `DirectAbortPrep(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1436-1443`) — on `m.stopping || ch.fd < 0` recheck failure, releases waiting session thread with `NULL`, calls `css_decrement_num_conn`, sends `HANDOFF_REJECT(SHUTDOWN)`, leaves `ch.fd` for `channel_thread_run` to close |
| `DirectCommit(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1410-1435`) — locks `ch.send_mutex -> m.registry_mutex`, re-checks `!m.stopping && ch.fd >= 0`, moves `client_fd = ch.fd; ch.fd = -1`, sets `entry.direct = true`, inserts into `m.registry`, then `session_start_release` |
| `ChannelExitAfterTransfer(c)` | `src/connection/adoption.cpp:channel_thread_run` (`1750-1756`, `1807-1826`) — exits `channel_done` seeing `ch->fd == -1` (does not close fd), scrubs `private_lru_index = -1` / `m_is_private_lru_enabled = false`, retires entry |
| `SessUnregister(c)`, `SessFinishClose(c)` | `src/connection/driver_session.cpp:run` (`1003-1038`) — calls `css_prepare_shutdown_conn(conn); css_free_conn(conn)`, scrubs `private_lru_index`, retires entry, calls `registry_session_finished(params.token)` (`src/connection/adoption.cpp:1077`, increments `active_finishers`, erases registry entry, skips `SESSION_END` for `direct`, decrements `active_finishers`), then `close(params.client_fd)` |
| `StopBegin`..`StopJoinChannels` | `src/connection/adoption.cpp:stop` (`1985-2080`) — sets `m->stopping = true`, joins `accept_thread`, shuts down live `ch->fd` under `send_mutex`, shuts down live `registry` fds + interrupts trans under `registry_mutex`, waits `m->registry.empty()`, waits `m->active_finishers == 0`, joins all channel threads, deletes `m` |

## Properties

| Property | Model | Kind | Claim |
|---|---|---|---|
| `NoStaleInterrupt`, `IdleNeverInterrupted`, `NoWrongReqInterrupt`, `NoWrongSidInterrupt`, `PartialStillAwaiting` | ThinCancel | invariant | C1 (`NoStaleInterrupt` and `IdleNeverInterrupted` except while an upload is open: C4) |
| `NoValidRefused` | ThinCancel | invariant | C3 |
| `NoUploadCancelMissed`, `IdleNeverInterrupted` | ThinCancel | invariant | C4 (`IdleNeverInterrupted`: an interrupt on a session with no request and no upload is a KILL QUERY's) |
| `KillKept` | ThinCancel | invariant | C5 |
| `SingleFdOwner`, `NoBadFdOp`, `NoManagerUaf`, `NoDirectSessionEnd`, `NoOrphanSessionAtFree`, `NoFdLeakAtFree` | DirectConnectFd | invariant | C2 |
| `TypeOK`, `IndInv` | both | invariants | — |

## Mutants

| Mutant cfg | Claim | Fault injected | Expected violation |
|---|---|---|---|
| `ThinCancel.mutant-no-drain` | C1 | fire-and-forget cancel without draining `CANCEL_REPLY` before next request | `NoWrongReqInterrupt` |
| `ThinCancel.mutant-no-sid-check` | C1 | `handle_cancel` skips `session_id` check | `NoWrongSidInterrupt` |
| `ThinCancel.mutant-exec-only` | C3 | `6a06b1e675`: `handle_cancel` accepts a cancel only while a request executes | `NoValidRefused` |
| `ThinCancel.mutant-ack-no-upload` | C4 | an idle cancel is accepted but `upload_open` is not read: the open upload is not interrupted | `NoUploadCancelMissed` |
| `ThinCancel.mutant-no-keep` | C4 | `registry_request_end` clears the interrupt although the upload stays open | `NoUploadCancelMissed` |
| `ThinCancel.mutant-driver-no-sid-check` | C1 | `handle_cancel` skips the `session_id` check (driver client, open upload) | `NoWrongSidInterrupt` |
| `ThinCancel.mutant-clear-always` | C5 | the request boundaries clear the interrupt whether or not the session's cancel set it (the fold before 2026-12-19) | `KillKept` |
| `ThinCancel.mutant-clear-on-partial` | C1 | old `cdb9da11e:csql_wire.c:1003`: clears `wire_Awaiting_reply` on partial frame | `PartialStillAwaiting` |
| `DirectConnectFd.mutant-old-transfer` | C2 | old `cdb9da11e:adoption.cpp:1661`: clears `ch.fd` before `registry_mutex` without `stopping` recheck | `NoManagerUaf` |
| `DirectConnectFd.mutant-no-stop-recheck` | C2 | atomic transfer without `m.stopping` recheck under `registry_mutex` | `NoManagerUaf` |
| `DirectConnectFd.mutant-double-close` | C2 | channel closes `ch.fd` even after transferring ownership | `NoBadFdOp` |
| `DirectConnectFd.mutant-direct-session-end` | C2 | `registry_session_finished` sends `SESSION_END` for a `direct` session | `NoDirectSessionEnd` |
| `DirectConnectFd.mutant-leak-num-conn` | C2 | forgets `css_decrement_num_conn` on reject/spawn failure | `NoOrphanSessionAtFree` |

`no_stop_recheck` and `old_transfer_before_reg` have a second protection in the code (#728, cubrid-tla P74):
`stop_log_writers ()` waits until the registry is empty before `adopt.stop.finished`
(`src/connection/adoption.cpp:3059` at `cas-fold-v2` `ce364a1380`, added by `62771feb1f` for a peer's log receiver),
so a session the planted commit registers after `StopWaitReg` holds the stop there and the manager is never freed
under it. Both patches also remove that wait (`while (false && !m->registry.empty ())`); `NoManagerUaf` holds by either
protection.

Removed (2026-12-13, #706, the principle "a model wider than the code is fixed, and a mutant other code masks leaves
the model"): `old_shortcut` (thin and driver) and `no_clear_on_end`, an interrupt left on a session with no request
and no upload. `cas_process_request` clears the session transaction's interrupt before every request that finds no
upload open (`src/broker/cas_dispatch.c:646-649`: `db_set_interrupt (0)`, which in the server reaches
`xlogtb_set_interrupt` of the session's transaction, `src/transaction/locator_cl.c:195-198`), before
`registry_request_begin` (`cas_dispatch.c:824`); `SrvStartK` now does the same, so a stale interrupt never reaches the
next request (`NoStaleInterrupt` holds on these plants). `IdleNeverInterrupted` and `IndInv` are unchanged.

Removed (2026-12-13, #706, the principle "a mutant other code masks leaves the model"): `close_before_unreg`, the
session closing `client_fd` before `registry_session_finished`. The code masks it: `driver_session_run` calls
`registry_begin_session_cleanup` (`src/connection/driver_session.cpp:1018`), which sets the binding's `client_fd` to
-1 under `binding->mutex` (`src/connection/adoption.cpp:546`), before the close (`driver_session.cpp:1088`), and
`stop ()` shuts down only a pinned binding's `client_fd` (`adoption.cpp:2566`). A close before the sign-off can no
longer be shut down by the stop; the planted build, driven along the model's counterexample, leaves it at
`SessCloseEarly` (no registered session holds the descriptor). The trace reject
`DirectConnectFdTrace.reject-close-before-unreg` stays: the recorded order is the code's.

## Witnesses

| Witness cfg | Outcome reached |
|---|---|
| `ThinCancel.witness-good-cancel`, `witness-partial-cancel`, `witness-two-reqs` | a thin csql cancel aborts its own request; after a partial frame; two requests complete |
| `ThinCancel.witness-upload-hit` | a `data` / `end` request ends interrupted by a cancel that was pending at its start |
| `ThinCancel.witness-idle-ack` | a session with no request and no upload accepts a cancel |
| `ThinCancel.witness-late-kept` | a cancel too late for its request stays pending on the open upload |
| `ThinCancel.witness-abort-clear` | an abort request ends an upload that owed a cancel |
| `ThinCancel.witness-kill-hit` | a request ends interrupted by a KILL QUERY sent while the session waited |
| `DirectConnectFd.witness-commit-stop`, `witness-fd-reused` | (unchanged) |

## Trace validation

`Kill` has no recorded run: the runs below predate it. The witness `ThinCancel.witness-kill-hit` and the mutant
`clear-always` drive it in the code (Path tests) instead; the other mutant, witness and trace cfgs keep `MaxKill = 0`
and their paths of 2026-12-13.

Recorded on 2026-12-04 from a temporary `TLATRACE`-instrumented `optdebug` build of `cas-fold-v2` `fce42c80e7` (`libcubrid.so.11.5` `8a25b2b75289`, reverted immediately after capture; scripts `tools/fold-v2/harness/b5/trace/{instrument.py,capture.sh,convert.py}` and `tools/fold-v2/harness/m661/trace/{capture_upload.sh,probe_trace.py}`, patch `m661/trace/instrumented.diff`). Events carry `CLOCK_MONOTONIC` timestamps and are merged into `ThinCancelTraceData.tla` and `DirectConnectFdTraceData.tla` with zero hidden steps. The driver runs record the request bracket in `cas_dispatch.c` (`DrvStart fc up`, `DrvFinish fc up err`), `handle_cancel` (`cancelled`, `hit`) and the probe's own `SendReq` / `RecvFinal` / `DriverCancel` / `SpoofCancel`.

| Run | Model | Raw log | Covers |
|---|---|---|---|
| `cancel` | `ThinCancelTrace` | `traces/cancel-real.log` (24 events) | Req 1 `SELECT SLEEP(10)` interrupted by `SIGINT` (`CANCEL` -> `CANCEL_REPLY{1}` -> `CancelEof` -> `SrvFinishInterrupted`); Req 2 `>1 MiB` partial frame (`SrvPartial` -> `RecvPartial`) + `SELECT SLEEP(10)` interrupted by `SIGINT`; Req 3 `SELECT 4242` completes normally with no stale interrupt |
| `spoof` | `ThinCancelTrace` | `traces/cancel-spoof.log` (10 events) | Req 1 `SELECT SLEEP(2)` receives spoofed `session_id` `CANCEL` -> `SrvHandleCancel(sid_ok=0, cancelled=0)` -> Req 1 and Req 2 complete normally |
| `upload-between` | `ThinCancelTrace` (`Client = "driver"`) | `traces/upload-between.log` (22 events) | `STREAM_INIT` leaves the upload open; `QC` between the requests -> `SrvHandleCancel(cancelled=1, hit=1)`; `STREAM_SEND_DATA` -> `SrvFinishInterrupted`; a new bundled upload and the commit complete |
| `upload-abort` | `ThinCancelTrace` (`Client = "driver"`) | `traces/upload-abort.log` (34 events) | open upload + `QC` (`hit=1`); `GET_DB_VERSION` refused, upload and cancel stay; `STREAM_ABORT` ends normally and clears it; `QC` on the idle session -> `cancelled=1, hit=0`; new upload; forged `QC` -> `cancelled=0, hit=0`; FINAL `STREAM_SEND_DATA` completes |
| `upload-late` | `ThinCancelTrace` (`Client = "driver"`) | `traces/upload-late.log` (22 events) | `QC` while a slow `STREAM_SEND_DATA` runs (`exec=1`, `hit=1`): the request ends normally with the upload open and the interrupt kept; the next `STREAM_SEND_DATA` ends interrupted |
| `lifecycle` | `DirectConnectFdTrace` | `traces/fd-lifecycle.log` (20 events) | Slot 1 `Accept(fd=182)` -> `DirectRejectEarly` (`client_type=1`); Slot 2 `Accept(fd=181)` -> `DirectPrep` -> `DirectCommit` -> `ChannelExitAfterTransfer` -> `SessUnregister(direct_sess_end=0)` -> `SessFinishClose`; Slot 3 `Accept(fd=182)` (real OS fd reuse) -> `DirectCommit` -> `StopBegin`..`StopShutRegistry` -> `SessUnregister` -> `StopWaitReg` -> `SessFinishClose` -> `StopWaitFinishers` -> `StopJoinChannels` |

Rejected traces (`expect: pass` on `TraceNotDone` — TLC rejects the trace before completion):
- `ThinCancelTrace.reject-wrong-sid-hit.cfg`: tampered `CancelSpoof` where wrong-`sid` cancel claims `cancelled=1`.
- `ThinCancelTrace.reject-stale-int.cfg`: tampered `CancelReal` where Req 3 ends with `SrvFinishInterrupted` without a cancel.
- `ThinCancelTrace.reject-upload-missed.cfg`: tampered `UploadBetween` where the `STREAM_SEND_DATA` after the accepted cancel ends normally.
- `ThinCancelTrace.reject-idle-hit.cfg`: tampered `UploadAbort` where the idle session's accepted cancel claims `hit=1`.
- `DirectConnectFdTrace.reject-close-before-unreg.cfg`: tampered `FdLifecycle` swapping `SessFinishClose` ahead of `SessUnregister`.
- `DirectConnectFdTrace.reject-direct-session-end.cfg`: tampered `FdLifecycle` emitting `direct_sess_end=1`.

## Dead expressions

- `ThinCancel.tla:297`, `298`, `302`-`304` (`RecvPartial`), `326`, `327`, `333`, `334` (`Sigint`), `342`, `343`, `349`-`352` (`CancelWakeSend`), `359`, `360`, `365`, `366` (`CancelWakeDrop`), `376`, `377`, `382`-`386` (`CancelSend`), `393`, `394`, `398`-`401` (`CancelEof`), `480`, `481`, `486`, `487` (`SrvPartial`): the thin csql's actions, dead in the `Client = "driver"` cfgs only (`Sigint` is guarded by `Client = "thin"`, the driver cfgs run `MaxFrames = 1`); the `Client = "thin"` cfgs fire them.
- `ThinCancel.tla:429`-`431`, `436`, `437` (`DriverCancel`): guarded by `Client = "driver"`, dead in the `Client = "thin"` cfgs only; the driver cfgs fire it.
- `DirectConnectFd.tla:236`, `DirectConnectFd.tla:237`: mutant-only branch (`Mutant = "double_close"`) in `ChannelExitAfterTransfer`.

## Fault model

| Fault | Modeled | How / why not |
|---|---|---|
| SIGINT at any point (wait, partial, idle) | yes | `Sigint` |
| a driver's cancel at any point (request running, between an upload's requests, idle session) | yes | `DriverCancel` (`sid = 3`) |
| another transaction's KILL QUERY at any point | yes | `Kill`, at most `MaxKill` (1 in the main and scale cfgs) |
| session closing (`binding->closing`) | no | `handle_cancel` refuses under the same mutex; the session's requests have ended, so no claim reads it |
| spoofed / stale-TID cancel | yes | `SpoofCancel` (`sid = 2`) |
| server shutdown (`stop()`) mid-`DIRECT_CONNECT` | yes | `StopBegin`..`StopJoinChannels` |
| OS fd reuse after close | yes | `fdGen` incarnation counter in `Accept` |
| reject / spawn failure | yes | `DirectRejectEarly`, `DirectAbortPrep` |

## Findings

1. **H1 (`csql_wire.c:1506` stale interrupt / fire-and-forget cancel race)**: In old `cdb9da11e`, `handle_cancel` interrupted idle sessions and `wire_cancel_send` did not wait for completion or synchronize with the next request (`ThinCancel.mutant-no-drain`; the stale interrupt is also cleared at the next request's start, see "Mutants"). Fixed with `CANCEL_REPLY`, `binding->executing`, `registry_request_begin`/`registry_request_end`, and generation-tagged `wire_Cancel_inflight` drain.
2. **H2 (`csql_wire.c:1003` partial-frame cancel drop)**: Old `cdb9da11e` cleared `wire_Awaiting_reply` on the first reply header before checking `CAS_CSQL_CHUNK_MORE` (`ThinCancel.mutant-clear-on-partial`). Fixed by keeping `wire_Active_gen` set across `CAS_CSQL_CHUNK_MORE` frames.
3. **H3 (`adoption.cpp:1727` `DIRECT_CONNECT` transfer-before-registry / missing `stopping` recheck)**: Old `cdb9da11e` cleared `ch.fd` before `registry_mutex` and did not re-check `m.stopping` under `ch.send_mutex -> m.registry_mutex` (`DirectConnectFd.mutant-old-transfer`, `DirectConnectFd.mutant-no-stop-recheck`). Fixed with atomic `ch.send_mutex -> m.registry_mutex` transfer + `m.stopping` recheck.
4. **H4 (2026-12-19, request boundaries dropped a KILL QUERY)**: the request start (`locator_set_sig_interrupt (0)`, made unconditional in `SERVER_MODE` by `11848adef9`) and `registry_request_end` cleared every interrupt of the session's transaction, so a KILL QUERY sent between a driver's fetches, or between a thin csql's statements, was lost and the next request ran (`ThinCancel.mutant-clear-always`, `KillKept`). Found by develop's `cbrd_28681`, `cbrd_28682`, `cbrd_26218` (the next fetch returned rows, develop `-4`). Fixed with `tdes->cancel_interrupt`, `logtb_set_tran_index_cancel` and `logtb_clear_tran_index_cancel`.
5. **Non-model runtime finding (`driver_session.cpp:1011` `css_Num_current_client` leak)**: Caught by `repro_entry.sh` Round 3 (>100 adopted/`DIRECT_CONNECT` sessions in one server lifetime). `driver_session::run` called `css_free_conn(conn)` without `css_prepare_shutdown_conn(conn)`, permanently leaking `css_Num_current_client`. Fixed in `6a06b1e675`.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

Engine fork, `unit_tests/tla_paths/` (cubrid-unit-test `TLA-PATHS.md`; [#706](https://github.com/xmilex-git/workspace/issues/706)).
The path files are `CBRD-27430-B5/<cfg>.path`, the planted defects `CBRD-27430-B5/mutants/<Mutant>.patch`.

### DirectConnectFd

`test_direct_fd_paths.cpp` boots the server in its process on a database of its own (`dfpdb`) and starts the
adoption manager. `acc`: the accept thread, parked at `adopt.accept.wait`; `Accept` is the tool's connect to the
adoption socket and one turn of the thread, and the descriptor it got (the one a channel holds that the test does not
know yet, `bridge_adoption_peek`) stands for the model's descriptor number from then on. `ch<c>`: the channel thread,
`DirectPrep` to `adopt.direct.prepped`, `DirectCommit` to `adopt.direct.committed`, `DirectRejectEarly` (a
DIRECT_CONNECT for another database) and `DirectAbortPrep` (the choice `adopt.direct.refuse` before the stop) to the
tool's HANDOFF_REJECT and `adopt.chan.closed`, `ChannelExitAfterTransfer` to `adopt.chan.closed`. `s<c>`: the session
thread; `SessUnregister` is the tool leaving and the session reaching `adopt.finish.erased`, then
`adopt.finish.direct` (a direct session's end, which goes to no broker) or `adopt.finish.picked`; after the stop freed
the manager (the planted `no_stop_recheck` and `old_transfer_before_reg`) it parks at `drv.sess.deact`, its seat freed
and its sign-off against the freed manager next. `SessFinishClose` to `drv.sess.closed`. `k`: `stop ()` at
`adopt.stop.*` (the accept thread is let go first: the stop joins it). Compared after every step: each descriptor's
`fdOpen`, whether a channel or a registered session holds it, the registry's size (`inReg`), the seats
(`connTaken`), `finishers`, `stopPhase` and `directSessEnd`.

Items: `witness-commit-stop`, `witness-fd-reused`, `DirectConnectFdTrace.witness-trace-lifecycle`, the two trace
rejects (`reject-close-before-unreg`, a reorder: left at the session's close; `reject-direct-session-end`,
`--flip directSessEnd=TRUE`), and the 5 mutants, each with its `_mc` twin.

### ThinCancel

Two binaries, each running one side's code with the test as the other (prefix `tla_` and `tla_client_`).

`test_thin_cancel_paths.cpp`, the server's side: the server in the test's process on a database of its own
(`tcpdb`), a stream kind of the test registered, and a direct session of a thin csql the test made with DIRECT_CONNECT.
`s`: the session's thread, parked at `cancel.req.begun` (`SrvStartK`: the request, written by the test at this step,
started after its interrupt clear and `registry_request_begin`), `cancel.partial.sent` (`SrvPartial`, by the choice
`cancel.partial.now`), `cancel.req.done` (its work done) and, for a cancel that must end a csql request,
`cancel.stmts.begun` (after `csql_execute_statements`' own interrupt clear, `csql.c:2567`). The request is the one the
path's `SrvStartK` names: `plain` a csql request `select repeat ('x', 20000); select sleep (0);` (the first statement's
output gives the partial frame, `SLEEP` checks the interrupt before it waits), `init`, `data`, `end`, `abort` the
upload's `STREAM_INIT` (FINAL when the upload does not stay open), `STREAM_SEND_DATA`, `STREAM_END`, `STREAM_ABORT`,
`other` `GET_DB_VERSION`. `SrvFinishNormal` and `SrvFinishInterrupted` let the session write its reply, which tells
them apart (`ER_INTERRUPTED` as the CAS error, or in a csql reply's error record). `c<id>`: the channel thread of
each cancel's connection, parked at `adopt.chan.recv` with the CANCEL read; `SrvHandleCancelM` is `handle_cancel` and
its CANCEL_REPLY. `CancelSend`, `SpoofCancel` (the session id + 1) and `DriverCancel` connect and write the cancel;
the thin csql's other steps are the test's marks. Compared after every step: `srvState` (`binding->executing`),
`upOpen` (`binding->upload_open`), `tranInt` (the transaction's interrupt), and at each cancel whether it was
accepted (the model's `CancelAcked`, or the trace reject's `ev_cancelled`).

A cancel taken while a csql request is between its start and its statements is cleared by `csql_execute_statements`
(`csql.c:2567`), and one taken after a statement committed by that commit (`transaction_sr.c:759`): the request ends
normally, which is the model's cancel too late for its request (`SrvFinishNormalU` with `tranInt`, which the end
clears). The fat csql runs the same `csql_execute_statements`, clear included. The driver puts a cancel that must end
the request after that clear.

`test_thin_cancel_client_paths.cpp`, the tool's side: `csql_wire.c` in a CS_MODE binary, the test as the server on a
socket pair (`bridge_wire_attach`) and on the adoption socket's path, where the cancel connects. `m`: the main thread,
`bridge_wire_roundtrip` to `wire.req.sent` (`SendReq`), `wire.frame.more` (`RecvPartial`), its return (`RecvFinal`).
`cx`: the cancel thread; `Sigint` is `csql_wire_cancel ()`, which wakes it to `wire.cancel.woke`, `CancelWakeSend` to
`wire.cancel.taken`, `CancelWakeDrop` to `wire.cancel.dropped`, `CancelSend` to `wire.cancel.sent`, `CancelEof` to
`wire.cancel.done`. The server's steps are the test's frames and its CANCEL_REPLY. Compared after every step:
`cltState`, `awaiting` (`wire_Active_gen`), `sem` (the semaphore's count, plus one while the woken thread has not
looked), `cancelState` and `partialRecvd`.

`Kill` (2026-12-19) is the test's `logtb_set_tran_index_interrupt (NULL, tran, true)` on the session's transaction, the
call `xlogtb_kill_or_interrupt_tran` makes for a KILL QUERY, at whatever site the session is parked.

Items: on the server's side every cfg but the tool's mutants (`no-drain`, `clear-on-partial`): the 8 witnesses (with
`kill-hit`), the 5
trace witnesses, the 4 trace rejects (`reject-idle-hit` `--flip tranInt=TRUE`, `reject-upload-missed`
`--flip upOpen=TRUE`, `reject-stale-int` and `reject-wrong-sid-hit` `--flip`, whose step carries the changed action or
`ev_cancelled`), the 6 server mutants (with `clear-always`); on the tool's side the thin csql's witnesses (`good-cancel`, `partial-cancel`,
`two-reqs`), its two trace witnesses and the tool's 2 mutants. Each with its `_mc` twin.

`mutant-paths` (2026-12-13, engine `wip/706`): DirectConnectFd 5 of 5, ThinCancel 5 of 5 on the server's side and 2 of
2 on the tool's (`MUTANT_PATHS_PREFIX=tla_client_`), `RESULT: OK` each; every kill is the planted build following its
path to the end.

## Result

2026-12-19 (#662 final gate, `Kill`, `mark`, C5 `KillKept`, mutant `clear_always`, witness `kill-hit`),
`tools/tla/tla-check --final docs/tla/CBRD-27430-B5`: **`RESULT: OK`**, 44 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B5-20261219-021159-3300904`: `ThinCancel` 118,457 / 35,424 (depth 29),
`ThinCancel.driver` 1,431,393 / 341,287 (22), `ThinCancel.scale-3` 1,096,259 / 271,578 (36),
`ThinCancel.scale-driver-4` 25,627,585 / 5,087,252 (28), all with `MaxKill = 1`; `DirectConnectFd` unchanged; 13
mutant cfgs with their violation (with `clear-always` -> `KillKept`), 10 witness cfgs reached (with `kill-hit`), 6
trace witnesses and 6 trace rejects (the recorded runs, `MaxKill = 0`), 3 Apalache `IndInv` (`IndInv` gained the
conjuncts of `mark`, `killPend`, `killIdle` and the KILL QUERY's `intOrigin` 97). Spec sha256 `ThinCancel.tla`
`5569fddc36b9`, `ThinCancelTrace.tla` `c7e3f245bb09`, `ThinCancelTraceData.tla` `2a38a999e3c4`, `DirectConnectFd.tla`
`820a999b258d`. Engine `cas-fold-v2` `c7de8a070a`. TLAPS 요청 없음. `Kill` has no recorded trace (Trace validation).
Path items at `c7de8a070a` (ThinCancel, ThinCancelTrace, the stream's StreamBoundary and B1a's HandoffPaths, whose
cancel or patches the change touched): 183 of 183 pass in the optdebug and the release unit build; `mutant-paths` B5
ThinCancel 6 of 6 killed (`clear_always` the pre-fix clear), B1a HandoffPaths 8 of 8, stream StreamBoundary 9 of 9,
`RESULT: OK` each.

2026-12-16 (#727, the request start's clear is `xlogtb_set_interrupt` called in place, no `enter_server`; spec unchanged), `tools/tla/tla-check --final docs/tla/CBRD-27430-B5`: **`RESULT: OK`**, 42 cfgs PASS, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-B5-20261216-201233-2838883`: the main and scale distinct state counts are the 2026-12-13 run's (`ThinCancel` 8,499, `.driver` 59,673, `.scale-3` 60,435, `.scale-driver-4` 778,163, `DirectConnectFd` 1,519, `.scale-3` 19,803), 3 Apalache `IndInv`. Path items at the landed `cas-fold-v2` `3dd812c5d4`: ThinCancel 24 and ThinCancelTrace 18, `_mc` twins included, pass.

2026-12-13 (#706, `ThinCancel`'s request start clears the interrupt, three mutants and `close_before_unreg`
removed), `tools/tla/tla-check docs/tla/CBRD-27430-B5`: **`RESULT: OK`**, 42 cfgs PASS, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-B5-20261213-093454-2605957`: `ThinCancel` 26,457 / 8,499 (depth 27),
`ThinCancel.driver` 232,763 / 59,673 (21), `ThinCancel.scale-3` 229,376 / 60,435 (35), `ThinCancel.scale-driver-4`
3,666,751 / 778,163 (27), `DirectConnectFd` 4,209 / 1,519 (16), `DirectConnectFd.scale-3` 68,383 / 19,803 (21); 12
mutant cfgs with their violation, 15 witness cfgs reached, 6 trace rejects, 3 Apalache `IndInv`. The distinct state
counts of the main and scale cfgs are the 2026-12-04 run's: the clear changes no state of the model without a defect.
The records below are the runs before.

2026-12-04 (ticket #661): `RESULT: OK` — `tools/tla/tla-check docs/tla/CBRD-27430-B5`, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-B5-20261204-081549-3508317`, 46 cfgs pass: 3 main (`ThinCancel` 8,499 distinct states depth 27, `ThinCancel.driver` 59,673 depth 21, `DirectConnectFd`), 3 scale (`ThinCancel.scale-3` 60,435 depth 35, `ThinCancel.scale-driver-4` 778,163 depth 27, `DirectConnectFd.scale-3`), 16 mutants, 9 witnesses, 3 Apalache `IndInv` (`ThinCancel.apalache-indinv` with `CInit`, `ThinCancel.apalache-indinv-driver` with `CInitDriver`, `DirectConnectFd.apalache-indinv`), 6 runtime trace witnesses, 6 trace rejects. TLAPS 요청 없음. Trace runs: instrumented optdebug build of `cas-fold-v2` `fce42c80e7` (`libcubrid.so.11.5` `8a25b2b75289`); gated builds of the same commit: optdebug `f82dddf0d07c`, release `70d75b183dd9`. Spec sha256: `ThinCancel.tla` `78fb9c7f647c`, `ThinCancelTrace.tla` `c7e3f245bb09`, `ThinCancelTraceData.tla` `2a38a999e3c4`, `DirectConnectFd.tla` `ea6b0bde4445` (unchanged).

Earlier record (2026-12-02, ticket #636, `6a06b1e675`): `RESULT: OK` — 29 cfgs (2 main, 2 scale-3, 11 mutants, 5 witnesses, 2 Apalache `IndInv`, 3 real runtime trace witnesses, 4 trace rejects).
