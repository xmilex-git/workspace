# CBRD-27430 B5 — thin csql cancel and DIRECT_CONNECT fd ownership

Code coordinates are re-grounded on `cas-fold-v2` `4df8dc8a64` (2026-12-04, map ticket #659); a coordinate that carries its own revision stays at that revision.

Map [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618), ticket
[B5 TLA+ 검증·이식 — thin csql 취소와 DIRECT_CONNECT fd 소유권](https://github.com/xmilex-git/workspace/issues/636).
Engine commit grounded: `cas-fold-v2` `6a06b1e675` (`libcubrid.so.11.5`: optdebug `06a2bf126b8c`, release `bfe5d608cf5c`).

Two standalone models:

- `ThinCancel` — thin csql SIGINT -> semaphore -> cancel thread -> adoption `CANCEL` / `CANCEL_REPLY` -> server session execution & partial frames (`csql_wire.c`, `adoption.cpp`, `cas_dispatch.c`, `cas_csql.cpp`, `broker_direct.cpp`).
- `DirectConnectFd` — local AF_UNIX `DIRECT_CONNECT` descriptor ownership transfer, registry handoff, `stop()`, and `num_conn` accounting (`adoption.cpp`, `driver_session.cpp`).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A thin csql cancel only aborts the request that was awaiting a reply: a cancel arriving after request end never leaves a pending interrupt on an idle session, a delayed cancel from request r1 never aborts request r2, a cancel with a wrong session id never interrupts the session, and partial frames (`CAS_CSQL_CHUNK_MORE`) keep the client awaiting a reply so Ctrl-C can still cancel streaming results. | ticket #636 C1; old `cdb9da11e` `csql_wire.c:1506` shortcut & `1003` partial-frame bug; ADR 0064 (`session_ref_body`); Q1 (`CANCEL_REPLY`) |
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
| `SrvStart` | `src/broker/cas_dispatch.c:cas_process_request` (`751`) -> `cubconn::adoption::registry_request_begin()` (`src/connection/adoption.cpp:563`, sets `binding->executing = true` under `binding->mutex`) |
| `SrvPartial` | `src/broker/cas_csql.cpp:csql_send_partial` (`239`, called from `csql_capture_write` `275`) |
| `SrvFinishNormal`, `SrvFinishInterrupted` | `src/broker/cas_dispatch.c:cas_process_request` (`882`, `954`) -> `cubconn::adoption::registry_request_end(tm_Tran_index)` (`src/connection/adoption.cpp:573`, sets `binding->executing = false` and clears `logtb_set_tran_index_interrupt(..., false)` under `binding->mutex` before reply write) |
| `SrvHandleCancel` | `src/connection/adoption.cpp:handle_cancel` (`1451`) — checks `!closing && tran_index != NULL_TRAN_INDEX && executing && port_ok && sid_ok` under `binding->mutex`, replies `CANCEL_REPLY{cancelled}`; broker `src/broker/broker_direct.cpp:brd_cancel` (`1628`, `1780`) maps `cancelled == 0` to `CAS_ER_QUERY_CANCEL` |

### DirectConnectFd

| Model variable / action | Code location (`4df8dc8a64`) |
|---|---|
| `Accept(c, f)` | `src/connection/adoption.cpp:accept_thread_run` (`1831`) — checks `!m->stopping`, bounds `m->channels.size()`, inserts `ch` with `ch->fd = fd` |
| `DirectRejectEarly(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1306`) — `SO_PEERCRED`, `BOOT_CSQL_CLIENT_TYPE`, `m.stopping`, `db_name`, `css_increment_num_conn` rejections return `false`; `channel_thread_run` (`1807`) closes `ch->fd` under `ch->send_mutex` |
| `DirectPrep(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1356-1382`) — `css_increment_num_conn`, spawns `session_thread_run` to acquire kernel `gettid()` token while `ch.fd` stays owned by channel |
| `DirectAbortPrep(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1436-1443`) — on `m.stopping || ch.fd < 0` recheck failure, releases waiting session thread with `NULL`, calls `css_decrement_num_conn`, sends `HANDOFF_REJECT(SHUTDOWN)`, leaves `ch.fd` for `channel_thread_run` to close |
| `DirectCommit(c)` | `src/connection/adoption.cpp:handle_direct_connect` (`1410-1435`) — locks `ch.send_mutex -> m.registry_mutex`, re-checks `!m.stopping && ch.fd >= 0`, moves `client_fd = ch.fd; ch.fd = -1`, sets `entry.direct = true`, inserts into `m.registry`, then `session_start_release` |
| `ChannelExitAfterTransfer(c)` | `src/connection/adoption.cpp:channel_thread_run` (`1750-1756`, `1807-1826`) — exits `channel_done` seeing `ch->fd == -1` (does not close fd), scrubs `private_lru_index = -1` / `m_is_private_lru_enabled = false`, retires entry |
| `SessUnregister(c)`, `SessFinishClose(c)` | `src/connection/driver_session.cpp:run` (`1003-1038`) — calls `css_prepare_shutdown_conn(conn); css_free_conn(conn)`, scrubs `private_lru_index`, retires entry, calls `registry_session_finished(params.token)` (`src/connection/adoption.cpp:1071`, increments `active_finishers`, erases registry entry, skips `SESSION_END` for `direct`, decrements `active_finishers`), then `close(params.client_fd)` |
| `StopBegin`..`StopJoinChannels` | `src/connection/adoption.cpp:stop` (`1985-2080`) — sets `m->stopping = true`, joins `accept_thread`, shuts down live `ch->fd` under `send_mutex`, shuts down live `registry` fds + interrupts trans under `registry_mutex`, waits `m->registry.empty()`, waits `m->active_finishers == 0`, joins all channel threads, deletes `m` |

## Properties

| Property | Model | Kind | Claim |
|---|---|---|---|
| `NoStaleInterrupt`, `IdleNeverInterrupted`, `NoWrongReqInterrupt`, `NoWrongSidInterrupt`, `PartialStillAwaiting` | ThinCancel | invariant | C1 |
| `SingleFdOwner`, `NoBadFdOp`, `NoManagerUaf`, `NoDirectSessionEnd`, `NoOrphanSessionAtFree`, `NoFdLeakAtFree` | DirectConnectFd | invariant | C2 |
| `TypeOK`, `IndInv` | both | invariants | — |

## Mutants

| Mutant cfg | Claim | Fault injected | Expected violation |
|---|---|---|---|
| `ThinCancel.mutant-old-shortcut` | C1 | old `cdb9da11e`: `handle_cancel` interrupts idle session | `NoStaleInterrupt` |
| `ThinCancel.mutant-no-clear-on-end` | C1 | server checks `executing` but omits clearing `tran_interrupt` on request end | `NoStaleInterrupt` |
| `ThinCancel.mutant-no-drain` | C1 | fire-and-forget cancel without draining `CANCEL_REPLY` before next request | `NoWrongReqInterrupt` |
| `ThinCancel.mutant-no-sid-check` | C1 | `handle_cancel` skips `session_id` check | `NoWrongSidInterrupt` |
| `ThinCancel.mutant-clear-on-partial` | C1 | old `cdb9da11e:csql_wire.c:1003`: clears `wire_Awaiting_reply` on partial frame | `PartialStillAwaiting` |
| `DirectConnectFd.mutant-old-transfer` | C2 | old `cdb9da11e:adoption.cpp:1661`: clears `ch.fd` before `registry_mutex` without `stopping` recheck | `NoManagerUaf` |
| `DirectConnectFd.mutant-no-stop-recheck` | C2 | atomic transfer without `m.stopping` recheck under `registry_mutex` | `NoManagerUaf` |
| `DirectConnectFd.mutant-double-close` | C2 | channel closes `ch.fd` even after transferring ownership | `NoBadFdOp` |
| `DirectConnectFd.mutant-close-before-unreg` | C2 | session closes `client_fd` before `registry_session_finished` | `NoBadFdOp` |
| `DirectConnectFd.mutant-direct-session-end` | C2 | `registry_session_finished` sends `SESSION_END` for a `direct` session | `NoDirectSessionEnd` |
| `DirectConnectFd.mutant-leak-num-conn` | C2 | forgets `css_decrement_num_conn` on reject/spawn failure | `NoOrphanSessionAtFree` |

## Trace validation

Recorded from a temporary `TLATRACE`-instrumented `optdebug` build of `cas-fold-v2` `6a06b1e675` (`libcubrid.so.11.5` `8606b98e66c9`, reverted immediately after capture; scripts in `tools/fold-v2/harness/b5/trace/`). Events carry `CLOCK_MONOTONIC` timestamps and are merged into `ThinCancelTraceData.tla` and `DirectConnectFdTraceData.tla` with zero hidden steps.

| Run | Model | Raw log | Covers |
|---|---|---|---|
| `cancel` | `ThinCancelTrace` | `traces/cancel-real.log` (24 events) | Req 1 `SELECT SLEEP(10)` interrupted by `SIGINT` (`CANCEL` -> `CANCEL_REPLY{1}` -> `CancelEof` -> `SrvFinishInterrupted`); Req 2 `>1 MiB` partial frame (`SrvPartial` -> `RecvPartial`) + `SELECT SLEEP(10)` interrupted by `SIGINT`; Req 3 `SELECT 4242` completes normally with no stale interrupt |
| `spoof` | `ThinCancelTrace` | `traces/cancel-spoof.log` (10 events) | Req 1 `SELECT SLEEP(2)` receives spoofed `session_id` `CANCEL` -> `SrvHandleCancel(sid_ok=0, cancelled=0)` -> Req 1 and Req 2 complete normally |
| `lifecycle` | `DirectConnectFdTrace` | `traces/fd-lifecycle.log` (20 events) | Slot 1 `Accept(fd=182)` -> `DirectRejectEarly` (`client_type=1`); Slot 2 `Accept(fd=181)` -> `DirectPrep` -> `DirectCommit` -> `ChannelExitAfterTransfer` -> `SessUnregister(direct_sess_end=0)` -> `SessFinishClose`; Slot 3 `Accept(fd=182)` (real OS fd reuse) -> `DirectCommit` -> `StopBegin`..`StopShutRegistry` -> `SessUnregister` -> `StopWaitReg` -> `SessFinishClose` -> `StopWaitFinishers` -> `StopJoinChannels` |

Rejected traces (`expect: pass` on `TraceNotDone` — TLC rejects the trace before completion):
- `ThinCancelTrace.reject-wrong-sid-hit.cfg`: tampered `CancelSpoof` where wrong-`sid` cancel claims `cancelled=1`.
- `ThinCancelTrace.reject-stale-int.cfg`: tampered `CancelReal` where Req 3 ends with `SrvFinishInterrupted` without a cancel.
- `DirectConnectFdTrace.reject-close-before-unreg.cfg`: tampered `FdLifecycle` swapping `SessFinishClose` ahead of `SessUnregister`.
- `DirectConnectFdTrace.reject-direct-session-end.cfg`: tampered `FdLifecycle` emitting `direct_sess_end=1`.

## Dead expressions

- `DirectConnectFd.tla:237`, `DirectConnectFd.tla:238`: mutant-only branch (`Mutant = "double_close"`) in `ChannelExitAfterTransfer`.
- `DirectConnectFd.tla:280`, `DirectConnectFd.tla:281`, `DirectConnectFd.tla:282`, `DirectConnectFd.tla:283`, `DirectConnectFd.tla:290`, `DirectConnectFd.tla:291`, `DirectConnectFd.tla:292`, `DirectConnectFd.tla:293`, `DirectConnectFd.tla:294`, `DirectConnectFd.tla:295`, `DirectConnectFd.tla:296`: mutant-only actions `SessCloseEarly` and `SessUnregLate` (`Mutant = "close_before_unreg"`).

## Fault model

| Fault | Modeled | How / why not |
|---|---|---|
| SIGINT at any point (wait, partial, idle) | yes | `Sigint` |
| spoofed / stale-TID cancel | yes | `SpoofCancel` (`sid = 2`) |
| server shutdown (`stop()`) mid-`DIRECT_CONNECT` | yes | `StopBegin`..`StopJoinChannels` |
| OS fd reuse after close | yes | `fdGen` incarnation counter in `Accept` |
| reject / spawn failure | yes | `DirectRejectEarly`, `DirectAbortPrep` |

## Findings

1. **H1 (`csql_wire.c:1506` stale interrupt / fire-and-forget cancel race)**: In old `cdb9da11e`, `handle_cancel` interrupted idle sessions and `wire_cancel_send` did not wait for completion or synchronize with the next request (`ThinCancel.mutant-old-shortcut`, `ThinCancel.mutant-no-clear-on-end`, `ThinCancel.mutant-no-drain`). Fixed with `CANCEL_REPLY`, `binding->executing`, `registry_request_begin`/`registry_request_end`, and generation-tagged `wire_Cancel_inflight` drain.
2. **H2 (`csql_wire.c:1003` partial-frame cancel drop)**: Old `cdb9da11e` cleared `wire_Awaiting_reply` on the first reply header before checking `CAS_CSQL_CHUNK_MORE` (`ThinCancel.mutant-clear-on-partial`). Fixed by keeping `wire_Active_gen` set across `CAS_CSQL_CHUNK_MORE` frames.
3. **H3 (`adoption.cpp:1727` `DIRECT_CONNECT` transfer-before-registry / missing `stopping` recheck)**: Old `cdb9da11e` cleared `ch.fd` before `registry_mutex` and did not re-check `m.stopping` under `ch.send_mutex -> m.registry_mutex` (`DirectConnectFd.mutant-old-transfer`, `DirectConnectFd.mutant-no-stop-recheck`). Fixed with atomic `ch.send_mutex -> m.registry_mutex` transfer + `m.stopping` recheck.
4. **Non-model runtime finding (`driver_session.cpp:1008` `css_Num_current_client` leak)**: Caught by `repro_entry.sh` Round 3 (>100 adopted/`DIRECT_CONNECT` sessions in one server lifetime). `driver_session::run` called `css_free_conn(conn)` without `css_prepare_shutdown_conn(conn)`, permanently leaking `css_Num_current_client`. Fixed in `6a06b1e675`.

## Result

`RESULT: OK` — all 29 cfgs pass (2 main, 2 scale-3, 11 mutants, 5 witnesses, 2 Apalache `IndInv`, 3 real runtime trace witnesses, 4 trace rejects).
