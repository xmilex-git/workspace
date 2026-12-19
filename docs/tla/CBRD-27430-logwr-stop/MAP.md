# CBRD-27430 logwr-stop — the server's stop against a fold session serving a peer's log receiver

Map ticket [서버 stop이 LOGWR 대기 중인 adoption 세션 스레드를 깨우지 못해 shutdown이 멈춤](https://github.com/xmilex-git/workspace/issues/716),
part of [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it stands before the
[final gate](https://github.com/xmilex-git/workspace/issues/662). Found by #710: with the HA test cluster's two nodes
stopped at once (fork `438af79cf2`), one node's `cub_server` stayed up about 60 s until cub_master killed it. Its main
thread waited in `cubconn::adoption::stop` for the registry to empty, and the session of the peer's log receiver was
parked in `xlogwr_get_log_pages` → `thread_suspend_with_other_mutex (INF_WAIT, THREAD_LOGWR_SUSPENDED)`.

develop stops its request workers in two phases (`server_support.c` `css_init`): every worker but a log writer
first (`css_shutdown_all_conn_except_log_writer`, `css_stop_all_workers (THREAD_STOP_WORKERS_EXCEPT_LOGWR)` →
`css_stop_non_log_writer` each 50 ms), then the shutdown's last log (`serial_flush_cache_pool_replicated`,
`logpb_force_flush_pages`), then the log writers (`css_stop_all_workers (THREAD_STOP_LOGWR)` → `css_stop_log_writer`
each 50 ms), so the peer gets the log of the whole shutdown. A fold session runs on a thread of its own, out of the
request worker pool, which `css_stop_all_workers` walks; before the change `adoption::stop` ran first, shut every
session's socket and raised its interrupt once, and woke no thread.

The change (fork `cas-fold-v2`, decisions D1–D3 and B of the orchestrator, 2026-12-13, principle "the fold keeps
develop's behavior"):

- D1 `adoption::stop_sessions` (`adoption.cpp:2532`) is the first phase for the sessions, round after round each
  50 ms, and leaves a session whose connection is in a log writer's request (`css_is_log_writer`: `stop_phase ==
  THREAD_STOP_LOGWR`); `adoption::stop_log_writers` (`adoption.cpp:2644`) is the log writers' phase after the
  shutdown's last flush (`server_support.c:772`, before `css_stop_all_workers (THREAD_STOP_LOGWR)`), then frees the
  manager. `adoption::stop` does both (the unit tests' stop).
- D3 each first-phase round also does `css_stop_non_log_writer` on the session's thread (`css_stop_session_thread`,
  `server_support.c:3126`): the wake of a thread suspended with `check_interrupt` and no lock wait, and
  `lock_force_thread_timeout_lock`.
- D2 the hangup watch of a thin tool's request (`cas_csql.cpp` `csql_hangup_watch::interrupt`) does what a
  connection worker does when its client closes (`handle_connection_close` → `net_server_wakeup_workers`):
  `css_wake_session_of_tran` (`connection_sr.c:1414`).
- B a log writer is woken with an interrupt holding `flush_start_mutex`, as the log flush wakes it
  (`css_stop_log_writer` `server_support.c:2995`, `net_server_wakeup_workers` `network_sr.c:1111-1177`).

Coordinates are at the dev head `756ccbfd88` (re-grounded when the commits land).

Module `LogwrStop`: the stop M, the receiver's session L, another session N, a log flush F of the running server, the
hangup watch H of L's request, and the peer (`palive`). Time is not modeled.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `StopEnds` | liveness | The stop ends, every session signed off, without the `_exit` of its wait: a session waiting in LOGWR, or in a wait whose own waker stops after the first phase (`NStopOnly`), is woken by the stop. Assumptions (orchestrator 2026-12-13, Q2): (a) weak fairness on the session threads, the stop, the hangup watch and the flush's wait for its writers' end; none on the log flush daemon (`FFlush`), which the claim does not need; (b) the peer of a log writer sends its next request or hangs up: `ha_copy_log_timeout` (default 5 s) bounds a silent peer (`log_writer.c:3255`). Excluded: `ha_copy_log_timeout = -1` with a peer that keeps its socket and never answers; the stop then ends by the `_exit (0)` after `shutdown_wait_time_in_secs`, as develop's `css_stop_all_workers`. | #716 body ("adoption::stop … LOGWR에 suspended된 세션 스레드도 css_stop_log_writer처럼 깨운다"); develop `css_stop_all_workers` (`server_support.c:3049`) |
| C2 | `TailDelivered` | safety | A peer still connected when the stop frees the manager has the log up to the end of the shutdown's tail flush (`server_support.c:761-764`, `tailEnd`) when its session was a log writer at the stop's first round. Not covered, as on develop: the log written after the tail flush (`boot_server_shutdown`), and a receiver whose request entered LOGWR only after the first round (it is stopped as any session, `witness-stopped-while-req`). | orchestrator 2026-12-13 (확인할 것 1; Q1 fixed this scope); develop `css_init` ("stop log writers; each first sends the log up to its end") |
| C3 | `NoUseAfterFree` | safety | No session's sign-off touches the adoption manager after its delete. | B1a C5 (`docs/tla/CBRD-27430-B1a`); orchestrator 2026-12-13 (확인할 것 1) |
| C4 | `HangupWakes` | safety | Once the hangup watch of L's request has woken L's transaction, L is not left in its LOGWR wait with no signal. | develop `handle_connection_close` → `net_server_wakeup_workers` (`network_sr.c` switch, `THREAD_LOGWR_SUSPENDED`: wake); orchestrator 2026-12-13 (D2) |

Not claimed:

- A spurious return of the LOGWR wait (`Spurious`): `xlogwr_get_log_pages` ends with `ER_FAILED` when the resume
  status is not `THREAD_LOGWR_RESUMED` (`log_writer.c:3170`), on develop too; the receiver connects again. The
  `spurious` cfg checks C3 and C4 with it; C2 does not hold under it.
- A hangup whose watch wakes L between L's registration and its status (`lpc = "pre"`): the wake holds
  `flush_start_mutex`, so it waits for L's wait, then wakes it. Without the lock (develop) it can be lost; see B.
- How long anything takes: the stop's rounds every 50 ms, the receiver's `ha_copy_log_timeout`.

## Refinement map

| Action | Code | One step because |
|---|---|---|
| `LEnter` | `xlogwr_get_log_pages`: `conn_entry->stop_phase = THREAD_STOP_LOGWR` (`log_writer.c:3069-3074`) | a plain store the stop reads without a lock, as develop's `css_is_log_writer` |
| `LReg` | `logwr_register_writer_entry` under `flush_start_mutex` (`log_writer.c:3096`): a new or DELAY entry copies at once (`logwr.copying`, then `LOG_CS_ENTER` at `log_writer.c:3186`: `lcs`), a WAIT entry goes on into the suspend holding the mutex (`logwr.registered`) | under `flush_start_mutex` (and `wr_list_mutex` inside); the copy's `LOG_CS` is held from here, in SYNC mode through the send and the peer's next request (`need_cs_exit_after_send`) |
| `LSet` | `thread_suspend_with_other_mutex`: `m_status = TS_WAIT`, `resume_status = THREAD_LOGWR_SUSPENDED` under `th_entry_lock` (`thread_entry.cpp:1059-1065`) | under `th_entry_lock`; `flush_start_mutex` still held |
| `LWait` | `pthread_cond_wait (&wakeup_cond, flush_start_mutex)` (`thread_entry.cpp:1073`): releases the mutex and waits | the wait's release is atomic with the wait; a signal sent before it is lost (`lsig`) |
| `LWoken` | the wait returns (`logwr.wait.woken`); no loop over the resume status | reacquires `flush_start_mutex` |
| `LCheck` | `logtb_is_interrupted` → error; `THREAD_RESUME_DUE_TO_INTERRUPT` → `logwr_is_delayed` → DELAY (`logwr.delayed`) or error; `THREAD_LOGWR_RESUMED` → pack (`logwr.checked`); other → `ER_FAILED` (`log_writer.c:3150-3180`) | one thread's local decisions after the wait |
| `LSend` | `logwr_pack_log_pages` (up to its area's size: short of the flushed end the status is DELAY, `log_writer.c:2930-2938`), an ASYNC request's `logwr_cs_exit` (3232-3236), `xlog_send_log_pages_to_client` on the session's socket (`logwr.sent`), or an error and the error exit (`logwr_cs_exit`, `logwr_write_end`, 3297-3303) | the send fails on a shut socket or a gone peer; the error exit is the same thread's next step with no shared step between |
| `LAwait` | `xlog_get_page_request_with_reply` (bounded by `ha_copy_log_timeout` after a DELAY copy, `log_writer.c:3255`), `logwr_cs_exit`, `logwr_write_end` (SYNC) (`logwr.requested`, `log_writer.c:3270`): `lcs` ends | the read fails on a shut socket or a gone peer; on that error `LOG_CS` is left at the error exit (`LEnd`) |
| `LEnd` | `error:` (`logwr.error`, `logwr_cs_exit`, `logwr_write_end`, `log_writer.c:3297-3303`), `fn_csql_request` returns `FN_CLOSE_CONN`, the watch's destructor joins its thread (`cas_csql.cpp:140-143`), the session's teardown to `registry_begin_session_cleanup` (`adopt.cleanup.cleared`) | the teardown is the session thread's own until the registry |
| `LSignOff` | `registry_session_finished`: erase under `registry_mutex` (`adopt.finish.erased`) | under `registry_mutex` |
| `FFlush`, `FEnd` | `logpb_flush_all_append_pages`, which runs under `LOG_CS` (so not while L holds it after a DELAY copy, `~lcs`): under `flush_start_mutex` and `wr_list_mutex` a WAIT entry becomes FETCH and a thread whose status is `LOGWR_SUSPENDED` is resumed (`log_page_buffer.c:3601-3655`, `logwr.flush.woke`); the flush then waits for the FETCH writers' end | under `flush_start_mutex` |
| `PHang` | the peer closes its socket | environment; not logged by the build (the trace spec's hidden step) |
| `HFire` | `csql_hangup_watch`'s thread: its poll of the session's socket sees the hangup (the peer's, or the stop's `shutdown`), `logwr.hangup`; a request that ends first stops and joins the watch (`cas_csql.cpp:140-143`), which never fires | the watch's own thread |
| `HIntr`, `HWake` | `csql_hangup_watch`'s thread: `logtb_set_tran_index_interrupt` (`kill.woke`), `net_server_wakeup_workers`, which takes `flush_start_mutex` before `th_entry_lock` for a thread whose status is `LOGWR_SUSPENDED` (`network_sr.c:1111-1177`) | the interrupt is one store; the wake one lock region |
| `NSusp`, `NWaker`, `NWoken`, `NDone`, `NEof`, `NEnd`, `NSignOff` | a driver's request (`cas_dispatch.c` `cancel.req.begun` … `cancel.req.done`) suspended in a wait (`suspend.wait`/`suspend.woken`; the path tests use a page latch wait, `pgbuf_timed_sleep`), the read of the session's socket (`drv.sess.loop_done`), the teardown and sign-off | as L |
| `MStop` | `stop_sessions`: `stopping`, the listen socket and accept thread, the channels shut (`adopt.stop.begun`, `adopt.stop.channels_shut`) | B1a's `StopBegin` … |
| `StopRound1` | one round of `stop_sessions` under `registry_mutex` (`adoption.cpp:2585-2615`): for each pinned session that is not a log writer, `shutdown (client_fd)`, `logtb_set_tran_index_interrupt`, `css_stop_session_thread (THREAD_STOP_WORKERS_EXCEPT_LOGWR)` (`adopt.stop.registry_shut`, then `adopt.stop.round`) | under `registry_mutex`; the pin keeps the session's thread entry from its cleanup |
| `StopDrained1` | no session but a log writer left: `adopt.stop.drained`, return | under `registry_mutex` |
| `StopTail`, `StopTailDone` | `serial_flush_cache_pool_replicated`, `logpb_force_flush_pages` (`server_support.c:761-764`) on the stop's thread: as `FFlush`, after L leaves `LOG_CS` | as `FFlush` |
| `StopRound2` | one round of `stop_log_writers` (`adoption.cpp:2655-2680`): `css_stop_session_thread (THREAD_STOP_LOGWR)` → `css_stop_log_writer` under `flush_start_mutex` (`adopt.logwr.round`) | under `registry_mutex`, then `flush_start_mutex`, then `th_entry_lock` |
| `StopFree` | the registry empty: finishers, channel joins, `delete` (`adopt.stop.finished`, `adopt.stop.joined`) | B1a's `StopFree` |

Lock order of the log writer's wake (B): `flush_start_mutex` → `th_entry_lock`, everywhere —
the flush (`log_page_buffer.c:3601` `flush_start_mutex`, `:3626-3640` `thread_lock_entry`), the waiter
(`log_writer.c:3096` `flush_start_mutex`, `thread_entry.cpp:1059` `th_entry_lock`; after the wait `:1094` with
`flush_start_mutex` held again), `css_stop_log_writer` (`server_support.c:2995` then
`thread_check_suspend_reason_and_wakeup`), `net_server_wakeup_workers` (`network_sr.c:1111` drops `th_entry_lock`,
`:1117` takes `flush_start_mutex`, then `th_entry_lock` again). The stop's round holds `registry_mutex` and a binding's
`mutex` (the pin) around them; no thread that holds `flush_start_mutex` or `th_entry_lock` takes those. `LOG_CS` comes
before both: the flush runs under it and takes `flush_start_mutex` inside; a DELAY copy takes it only after it left
`flush_start_mutex` (`log_writer.c:3184-3186`); the wakers hold no `LOG_CS`.

The same window on develop (B's defect, not fixed there): `css_stop_log_writer` (`server_support.c:2991` of develop
`6ec6ac955c`) and `net_server_wakeup_workers` (`network_sr.c`, `case THREAD_LOGWR_SUSPENDED: wakeup_now = true` under
`th_entry_lock` alone) wake a log writer without `flush_start_mutex`. A path test plants it: `mutants/wake_unlocked.patch`
removes the lock, and `LogwrStop.mutant-wake-unlocked` / `mutant-wake-unlocked-hangup` park the writer at
`logwr.wait.set` (its status set, `flush_start_mutex` held, not yet in `pthread_cond_wait`) while the stop's round or the
hangup watch wakes it; the signal is lost, the status is no longer `LOGWR_SUSPENDED`, and no later round or flush wakes
it.

## Fault table

| Fault | Modeled | Where |
|---|---|---|
| error return | yes | `LSend`, `LAwait` on a shut socket or a gone peer; `LCheck`'s interrupt |
| interrupt | yes | `StopRound1` (`lintr`), `HIntr` |
| lock timeout, deadlock victim | no | L holds no lock in its LOGWR request; N's lock wait is not the stop's: the deadlock detector wakes an interrupted lock waiter every 100 ms (`lock_force_timeout_expired_wait_transactions`, `lock_manager.c:10533`) |
| spurious wakeup | yes | `Spurious` (`LWoken` with no signal) in the `spurious` cfg |
| a wake before the wait | yes | `WakeL` while `lpc = "set"` (`wake_unlocked`) |
| crash, `kill -9` | no | the process ends either way; the stop frees nothing a later step reads |
| shutdown timeout `_exit` | no | C1 says the stop ends without it |
| the stop's shutdown of L's socket seen by L's hangup watch | yes | `StopRound1` sets `hpc` |
| OOM, checkpoint, vacuum, HA apply, nested statement | not applicable | no state of the claims |

Suspend reasons of a fold session thread at the stop (D3, `thread_entry.hpp` `thread_resume_suspend_status`; who ends
the wait during the first phase besides the stop's wake):

| Reason | A session thread there | Its own waker in the first phase | Before the change | After |
|---|---|---|---|---|
| `PGBUF_SUSPENDED` | a page latch wait | the holder's unfix; `pgbuf_timed_sleep`'s timeout | own waker | + generic wake |
| `JOB_QUEUE_SUSPENDED` | no (no suspend site in `src`) | — | — | — |
| `CSECT_READER/WRITER/PROMOTER_SUSPENDED` | a critical section | its holder's exit | own waker | generic wake skips no reason; csect waits have `check_interrupt` and end with the interrupt as on develop |
| `CSS_QUEUE_SUSPENDED` | no: a session's connection entry has no socket and no reader queues data for it | — | — | — |
| `HEAP_CLSREPR_SUSPENDED` | a class representation another thread loads | the loader | own waker | + generic wake |
| `LOCK_SUSPENDED` | a lock wait | the holder's release; the deadlock detector for an interrupted waiter (100 ms) | detector | + `lock_force_thread_timeout_lock` |
| `LOGWR_SUSPENDED` | the receiver's session | the next log flush only | **none** (#716) | phase 2 `css_stop_log_writer`, the hangup watch (D2), under `flush_start_mutex` (B) |
| `ALLOC_BCB_SUSPENDED` | a free buffer wait | a direct victim; its timeout | own waker | + generic wake |
| `DWB_QUEUE_SUSPENDED` | a double write buffer wait | the DWB flush; its timeout | own waker | + generic wake |
| `SLEEP_FUNC_SUSPENDED` | `SLEEP ()` | its time; `logtb_set_tran_index_interrupt` wakes it (`log_tran_table.c:3070`) | interrupt | same |
| `CONCURRENCY_SLOT_SUSPENDED` | a request waiting for a slot (#685) | a slot's release; the bounded wait (CBRD-28618) | own waker | + generic wake |

A thin tool's session (csql, a utility) also has its request's hangup watch: the stop's shutdown of its socket is a
hangup, and with D2 the watch wakes the thread as `net_server_wakeup_workers` does. A driver's session has no watch,
so for it D3 is the only wake of a wait whose waker stops after the first phase (`NStopOnly`).

## Mutants

| Mutant | cfg | Plants | Violates | Claim |
|---|---|---|---|---|
| `fold_now` | `mutant-fold-now` | the code before the change: one round that shuts and interrupts every session, log writers too, wakes none; the watch raises the interrupt alone | `StopEnds` | C1 |
| `fold_now` | `mutant-fold-now-tail` | as above, with a flush that wakes the writer | `TailDelivered` | C2 |
| `phase1_wake` | `mutant-phase1-wake` | option A: the first phase also shuts, interrupts and wakes a log writer | `TailDelivered` | C2 |
| `wake_once` | `mutant-wake-once` | the log writers' phase wakes only in its first round | `StopEnds` | C1 |
| `free_early` | `mutant-free-early` | `stop_log_writers` frees the manager without waiting for the sessions left | `NoUseAfterFree` | C3 |
| `hangup_intr_only` | `mutant-hangup-intr-only` | the watch raises the interrupt and wakes nothing | `HangupWakes` | C4 |
| `no_generic_wake` | `mutant-no-generic-wake` | the first phase's rounds do not do `css_stop_non_log_writer` on the thread | `StopEnds` | C1 |
| `wake_unlocked` | `mutant-wake-unlocked` | the log writer's wake without `flush_start_mutex` (develop) | `StopEnds` | C1 |
| `wake_unlocked` | `mutant-wake-unlocked-hangup` | as above, by the hangup watch | `HangupWakes` | C4 |

## Witnesses

| cfg | Outcome |
|---|---|
| `witness-tail-sent` | the stop frees the manager after the peer got the shutdown's last flush |
| `witness-delayed-resend` | the log writers' phase wakes L with log not yet sent; L sends it (DELAY) |
| `witness-stopped-while-req` | L is not yet a log writer at the first round: it is stopped as any session |
| `witness-hangup-woken` | the peer hangs up while L waits; the watch's wake ends the wait with the interrupt |
| `witness-n-woken-phase1` | the first phase's round wakes N from a wait |
| `witness-finished-stop` | the run of `liveness-stop` to its end (the path test of that cfg) |

## Dead expressions

- `LogwrStop.tla:155`: `LCheck`'s end on a resume status that is neither interrupt nor flush; reached only by a spurious return of
  the wait (`spurious` cfg, where it fires; `log_writer.c:3170` `ER_FAILED`).
- `LogwrStop.tla:224`, `LogwrStop.tla:225`: `WakeL`'s body as `StopRound1` calls it; only `phase1_wake` wakes a log writer in the first phase (the round
  skips a session whose thread `css_is_log_writer`, `adoption.cpp:2590`).
- `LogwrStop.tla:343`: `StopRound2`'s ELSE, a round on a session that is not a log writer; the first phase ends only when every
  session left is a log writer (`Drained1`), so only the mutants that skip the phase reach it.
- `LogwrStop.tla:357`: `Serving`'s body, in a cfg where the server stops.
- `LogwrStop.tla:262`, `LogwrStop.tla:263`, `LogwrStop.tla:264`: `NWaker` in a cfg with `NStopOnly = TRUE` (`liveness-stop`, `scale-3`): N's wait has no waker but the stop.
- `nostop` (`WithStop = FALSE`, `WithN = FALSE`; its actions are its `uncovered-ok` lines): `LogwrStop.tla:152`, `LogwrStop.tla:153` (`LCheck`'s interrupt
  branch: without the stop the resume status is interrupt only by the hangup watch's wake, which raised the
  transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions `LogwrStop.tla:257`, `LogwrStop.tla:258`, `LogwrStop.tla:259`, `LogwrStop.tla:262`, `LogwrStop.tla:263`, `LogwrStop.tla:264`, `LogwrStop.tla:266`, `LogwrStop.tla:267`, `LogwrStop.tla:268`, `LogwrStop.tla:271`, `LogwrStop.tla:272`, `LogwrStop.tla:273`, `LogwrStop.tla:275`, `LogwrStop.tla:276`, `LogwrStop.tla:277`, `LogwrStop.tla:279`, `LogwrStop.tla:280`, `LogwrStop.tla:281`, `LogwrStop.tla:283`, `LogwrStop.tla:284`, the stop's actions `LogwrStop.tla:288`, `LogwrStop.tla:289`, `LogwrStop.tla:290`, `LogwrStop.tla:302`, `LogwrStop.tla:303`, `LogwrStop.tla:305`, `LogwrStop.tla:306`, `LogwrStop.tla:307`, `LogwrStop.tla:308`, `LogwrStop.tla:310`, `LogwrStop.tla:311`, `LogwrStop.tla:312`, `LogwrStop.tla:313`, `LogwrStop.tla:314`, `LogwrStop.tla:320`, `LogwrStop.tla:321`, `LogwrStop.tla:322`, `LogwrStop.tla:327`, `LogwrStop.tla:328`, `LogwrStop.tla:329`, `LogwrStop.tla:330`, `LogwrStop.tla:331`, `LogwrStop.tla:332`, `LogwrStop.tla:333`, `LogwrStop.tla:335`, `LogwrStop.tla:336`, `LogwrStop.tla:337`, `LogwrStop.tla:342`, `LogwrStop.tla:343`, `LogwrStop.tla:344`, `LogwrStop.tla:345`, `LogwrStop.tla:348`, `LogwrStop.tla:349`, `LogwrStop.tla:350`.

## Counterexamples

- Model error, found by the path test of `witness-stopped-while-req` (2026-12-13): the path had the stop's tail flush
  run while L, its send failed on the shut socket, had not left `xlogwr_get_log_pages`; the code's flush waited for
  `LOG_CS`, which a DELAY entry's copy holds from `log_writer.c:3186` to `logwr.requested` (3270) or the error exit
  (3297-3303). `lcs` and the flushes' `~lcs` guard model it; every cfg kept its verdict.
- Model error, found by the instrumented build's runs of the HA test cluster (2026-12-13): the code registered L's
  entry DELAY again after a send, so it copied at once without a wait; `logwr_pack_log_pages` stops at the size of
  its area and, short of the flushed end, returns DELAY (`log_writer.c:2930-2938`), which `logwr_write_end` keeps
  for the next registration (`logwr_register_writer_entry`, `log_writer.c:2639`). `LSend` now sends any prefix up to
  the flushed end and sets `ldelay` when it stops short; every cfg kept its verdict.
- Model errors, found by trace validation of the instrumented build's HA runs (2026-12-13), each a step the code
  takes that the model refused; every claim cfg kept its verdict after each fix:
  - the peer's receiver asks in ASYNC mode while it catches up, and an ASYNC request leaves `LOG_CS` before the send
    (`log_writer.c:3232-3236`): `LSend` keeps `lcs` only for a SYNC request (a choice of the peer);
  - the hangup watch fires only when its poll sees the hangup, and a request that ends first stops and joins it
    without a fire: `PHang` (the peer goes) and `HFire` (the watch sees it, `logwr.hangup`) are two steps;
  - a failed send, read or check goes at once to the error exit, whose `logwr_cs_exit` and `logwr_write_end` end
    `LOG_CS` and the FETCH a flush waits for, before the session's teardown (`LEnd`): the step into `end` clears
    `lcs` and `lfetch`;
  - the log of one flush may take more than one send: a flush adds two units of log (`Unit`).
- No correct-variant cfg has a counterexample.

## Trace validation

`LogwrStopTrace.tla` over `LogwrStopTraceData.tla` (`tools/tla/trace2tla` of `traces/*.log`, which `convert.py` made
from the TLATRACE lines of the instrumented build, `tools/fold-v2/harness/r716/instrumented.diff` and
`instrumented-driver.diff`). Accepted (`witness-trace-*`): the path runs `tail-sent`, `delayed-resend`,
`stopped-while-req`, `hangup-woken` (to the first stop: the test's teardown stops without the tail flush) and both
servers of a free run of the HA cluster's parallel stop (`FoldHa.NodeAddressIsTrustedLikeOwnHost`, `ha-node-a`,
`ha-node-b`: catch-up sends, ASYNC and SYNC requests, the peer's hangup seen by the watch, the stop's two phases),
and the active server of `FoldHa.ReceiverStopsAndStarts` (`receiver-restart`: the receiver's session ended by the
watch's wake, the next receiver's session on the same thread entry served to the stop).
Refused (`reject-*`): `tail-sent-wake-dropped` (the log writers' round removed: L wakes with no wake) and
`ha-node-a-tail-before-drain` (the tail flush moved before the first phase drained). The peer's hangup is a hidden
step: the build logs only the watch's sight of it.

## Found while verifying

- The fold session's thread entry kept `resume_status` across requests and sessions (a request worker's is reset by
  `entry_manager::recycle_context`, `thread_entry_task.cpp:101`). With D2 a log writer woken by an interrupt left
  `THREAD_RESUME_DUE_TO_INTERRUPT` on its entry, the next receiver's session on the same entry read it after its first
  copy as an interrupt of its own (`log_writer.c:3189-3193`), fixed the end of the log it sends (`entry->eof_lsa`),
  and the peer's applier stopped there: `FoldHa.ReceiverStopsAndStarts`, `ReceiverStartedByHand`,
  `SlaveServerDiesAndComesBack` failed on the change (passed on `cc37cbb57c`; the change without D2 passed, with D2
  and without B failed, an interrupt plus a direct wake failed). The copy log held the row (`after-restart` in
  `hadb_lgat`) with its header's `eof_lsa` at 205|11176 behind it. Fixed at the fold request boundary
  (`enter_server`'s outermost request sets `THREAD_RESUME_NONE`, fork `7c443280d4`); the three items pass. The model
  has one session per run and does not model the entry's reuse; the HA items are its check.

## Bounds

Main cfg: `MaxFlush = 2`, one L, one N, peer hangup on, `Spurious = FALSE`. Scale: `MaxFlush = 3` with
`NStopOnly = TRUE`. Liveness (`liveness-stop`): `MaxFlush = 1`, `NStopOnly = TRUE`, peer hangup on. Apalache
(`apalache-indinv`): IndInv inductive for `MaxFlush` in 1..3 and every value of the Boolean constants but `Spurious`.
One log writer session: a second one is the same session's thread under its own binding (the rounds walk the
registry).

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_logwr_stop_paths.cpp` (fork), one item per witness and mutant cfg (`tla_LogwrStop.*`,
`_mc` twins); `mutants/<Mutant>.patch` per Mutant value. The receiver's session is a real adoption session (a
LOG_COPIER `DIRECT_CONNECT` and its `CAS_CSQL_SUB_LOGWR` request); the test is its peer. N is a driver's request on a
direct session (`EXECUTE_BATCH` of a SELECT of the test table, waiting for the page latch the test's holder keeps on
the table's first heap page), so no hangup watch masks D3 (a csql request's `csql_hangup_watch` wakes it when the stop
closes the connection). Not the class record: a debug build's compile reads it first in a check with interrupts off
(`heap_does_exist` under `locator_is_exist_class_name_entry`), a wait the stop's wake passes by as
`css_stop_non_log_writer` does for any such wait; which read came first followed the catalog's layout (#748). A stuttering lasso's end is left when the code moves after it (a round, a wake).

## Result

2026-12-13, `tools/tla/tla-check docs/tla/CBRD-27430-logwr-stop`: `RESULT: OK`, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-logwr-stop-20261213-234051-3984624`.

| cfg | outcome | states (distinct) | depth |
|---|---|---|---|
| `LogwrStop` | pass | 217114 (63806) | 37 |
| `LogwrStop.scale-3` | pass | 273736 (82600) | 37 |
| `LogwrStop.spurious` | pass | 242831 (69924) | 37 |
| `LogwrStop.nostop` | pass | 1775 (853) | 25 |
| `LogwrStop.liveness-stop` | pass (`StopEnds`) | 46829 (14678) | 35 |
| 9 `mutant-*` | each its expected violation | 636 – 13506 | 13 – 27 |
| 6 `witness-*` | each reached | 193 – 27627 | 5 – 20 |
| `LogwrStop.apalache-indinv` | IndInv inductive (Apalache, `MaxFlush` 1..3, every Boolean constant but `Spurious`) | | |
| 7 `LogwrStopTrace.witness-trace-*` | accepted | 59 – 2715 | 19 – 207 |
| 2 `LogwrStopTrace.reject-*` | refused at the corrupted event | 99, 717 | 17, 196 |

TLAPS 요청 없음. Spec sha256: `LogwrStop.tla` 825e61021eb3…, `LogwrStopTrace.tla` 30ba4b29fae2…,
`LogwrStopTraceData.tla` 40aa3cf4f082….

Code: recorded on `560e361be3` fix, `ef8e4d0c54` step sites, `740a5425d0` path tests, `ab0b1fc21d`
request-boundary resume status (on `cc37cbb57c`); landed on fork `cas-fold-v2` as `62771feb1f`, `8fb11be3a9`,
`872be539c0` (the path test binary keeps its own `CUBRID_TMP`), `7c443280d4`, after `438af79cf2` (the HA cluster
stops both nodes' heartbeat at once), on `35069aa1cd`. At `7c443280d4`: unit-build optdebug and release exit 0,
mutant-paths LogwrStop 9/9 and B1a HandoffPaths 9/9 KILLED with no spec's patch STALE, fold+tla `-j 8` 1986/1986
(1388.75 s, 1-minute load 57–143). Trace build: `ab0b1fc21d` plus `tools/fold-v2/harness/r716/instrumented.diff`
and `instrumented-driver.diff`, optdebug unit install, libcubrid `51dab32fa773bbe3`.

Path tests (`unit_tests/tla_paths/test_logwr_stop_paths.cpp`, 15 paths × `_mc`): 17/17 items pass on optdebug;
`tools/tla/mutant-paths … CBRD-27430-logwr-stop`: `RESULT: OK`, 9/9 KILLED, no spec's patch STALE.
