# CBRD-27430 kill — KILL TRANSACTION and the shutdown's abort against a fold session thread

Map ticket [TT_WORKER·요청 풀 순회로 갈리는 develop 동작에서 폴드 세션 스레드가 빠지는 자리 전수 확인](https://github.com/xmilex-git/workspace/issues/687),
part of [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it stands before the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop a connection worker closes the
connection KILL TRANSACTION shut down, and on the way raises the transaction's interrupt and wakes its suspended
request workers (`net_server_wakeup_workers`); the shutdown aborts a transaction only when no request worker of
it is left (`css_count_transaction_worker_threads`). A fold session thread reads its driver's socket itself and
runs its requests in-process, outside the request worker pool, with the thread type of a connection worker: no
connection worker closed its connection, and the count never saw it. Measured on the fork at `6b9ce2cdfa`
(`tools/fold-v2/harness/r687/probe.sh`): after `KILL TRANSACTION <i>` a `SELECT SLEEP (30)` ran its whole time
(27.2 s after the kill), a long query was still running 87 s later, and an UPDATE waiting for a row lock got the
lock and succeeded; develop `7ccb5bc867` ended each in 20–90 ms.

The change (fork `cas-fold-v2`, `34f91d675e`): `css_shutdown_conn_by_tran_index` raises the interrupt for a session
and calls `net_server_wakeup_workers`; `enter_server` / `exit_server` mark the session thread as inside a request
(`in_process_request`), `thread_runs_client_request ()` asks "a request worker, or a session thread inside a
request", and `css_count_transaction_worker_threads` counts the session threads too.

Module `KillWake`: one session (its thread S and its driver), one killer K, the shutdown's aborter A, and the
shutdown's own interrupt. The model has no time: a statement suspended in SLEEP with no wake before it is the
statement that sleeps its whole time.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `KilledSeesInterrupt` | safety | When KILL TRANSACTION has returned, the driver's request the session was serving when its socket was shut has the transaction's interrupt before it, or has taken it, or has ended. | #687 item 8 and its resolution criterion ("KILL TRANSACTION ... develop CAS 와 같은 시간 안에 문장을 끝낸다"); develop `connection_worker.cpp` `handle_connection_close` → `net_server_wakeup_workers` |
| C2 | `KilledNotAsleep` | safety | When KILL TRANSACTION has returned, that request is not suspended in SLEEP without a wake before it. | #687 items 7 and 8; `arithmetic.c` SLEEP ("a query cancel wakes this thread at once via logtb_set_tran_index_interrupt()") |
| C3 | `NoAbortUnderRequest` | safety | The shutdown starts the abort of a transaction only on a count taken while its session thread was outside a request. | #687 item 3' (`log_manager.c` `log_abort_all_active_transaction`: "워커가 남은 트랜잭션은 abort 를 미룸") |
| C4 | `NoRetrySlamAfterObservedReuse` | safety | Once `xlogtb_kill_tran_index` has signaled a transaction, if a `TR_TABLE_CS` snapshot observes a different occupant (different `client_id`, or different `trid` when `target_client_id < 0`), it never calls `logtb_slam_transaction` again and finishes with `killed`. | `b7ec9cc997` (`cbrd_27299`) |
| C5 | `StopWhenSlotEmptyAfterSignal` | safety | Once `xlogtb_kill_tran_index` has signaled a transaction, if a snapshot observes an empty slot it finishes with `killed` rather than `not_found`. | `b7ec9cc997` `log_tran_table.c` |
| C6 | `MismatchBeforeSignalErrors` | safety | Before signaling, a user/host/pid mismatch never calls `logtb_slam_transaction` and returns `ER_CSS_KILL_DOES_NOTMATCH`. | `b7ec9cc997` `log_tran_table.c` |
| C7 | `LimitKilledIsShut` | safety | When the kill for `runtime_memory_limit` returns and it found the connection of the session open, the read side of the session's socket is shut. | CBRD-28848 `css_shutdown_conn_for_rtmem_limit` ("closes the connection"); workspace #754 |
| C8 | `InnocentNotHit` | safety | The kill interrupts no transaction of another session, also when that session took the transaction index that the killed one gave back. | comment of `css_shutdown_conn_for_rtmem_limit` ("so a reused tran_index is never hit") |
| C9 | `LimitKilledSeesInterrupt`, `LimitKilledNotAsleep` | safety | When the kill returns, the request it found has the interrupt before it, took it or ended; if it is suspended, it was woken. | as C1 and C2 |
| C10 | `KilledSessionFreed` | liveness | A session chosen by the kill ends, and the session daemon frees it. Its account is at 0 then. | `session_remove_expired_sessions` with `force_destroy` |

Not claimed:

- That a statement which reads no interrupt ends (a PL/CSQL loop reads it every 500 ms, `pl_execution_stack_context.hpp`).
- What the driver's next request does after the kill: the kernel still takes a request sent after the read side
  was shut, and the session serves it before it reads its end of file (`witness-served-after-shut`). The
  interrupted statement has rolled the killed transaction back by then.
- The session's retirement after its end of file. A session that is between two requests when the aborter counts
  it can enter its retirement's rollback while the abort task runs; the fork had this before the change, the
  change narrows it to the time outside a request, and it is recorded in the ticket's resolution as an
  observation, not as a finding of this model.
- The interrupt `net_server_wakeup_workers` raises after its count can outlive the request it counted (the
  request ends between the count and the raise, `KWake2`); the session's next step is its end of file, and the
  transaction's release clears the interrupt (`log_tran_table.c` `logtb_release_tran_index` path, line 1600).

## Refinement map

`cs` is `src/connection/connection_sr.c`, `ad` `src/connection/adoption.cpp`, `ni`
`src/communication/network_interface_cl.c`, `lt` `src/transaction/log_tran_table.c`, `ss`
`src/connection/server_support.c`, `ns` `src/communication/network_sr.c`, `ar` `src/query/arithmetic.c`, `cd`
`src/broker/cas_dispatch.c`, `lm` `src/transaction/log_manager.c`, at `34f91d675e`.

| Model step / variable | Code site | One step because |
|---|---|---|
| `buf`, `Send` | the driver's socket of the session (`params.client_fd`) | the kernel's socket buffer; the driver sends one request and waits for its reply |
| `Read`, `Eof` | `cd` `cas_process_request`: `net_read_int_keep_con_auto` / `net_read_header_keep_con_on` returns a request or an error | one `recv` by the session thread, the only reader of the socket |
| `shut` | `ad` `registry_shutdown_session`: `shutdown (fd, SHUT_RD)` | one system call under `registry_mutex` |
| `inreq`, `Enter`, `Leave` | `ni` `enter_server` (line 211) / `exit_server` (line 319): `thread_p->in_process_request` | a plain store by the thread itself; read by the counters without a lock, so the read is a step of its own (`KCount`, `ACount`) |
| `intr` | `lt` `tdes->interrupt` | an atomic store (`logtb_set_tran_index_interrupt`) or a store by the transaction's own thread (`logtb_is_interrupted_tdes` with `clear`) |
| `Check` | `lt` `logtb_is_interrupted_tdes` (`clear = true`) on the session thread | the read and the clear are the thread's own; the killer only raises |
| `Sleep` | `ar` SLEEP: under the thread entry lock, `logtb_is_interrupted` false, then `thread_suspend_timeout_wakeup_and_unlock_entry` | the check and the suspend are under the entry lock, which the wait releases |
| `resumed`, `Woken`, `SleepOver` | `thread_entry.cpp` `resume_status` of the session thread | read and written under the entry lock |
| `Reply` | `ad` `registry_request_end`: `logtb_set_tran_index_interrupt (..., false)` at the end of the driver's request | under the binding's mutex, by the session thread |
| `KShut`, `victim` | `cs` `css_shutdown_conn_by_tran_index` → `ad` `registry_shutdown_session` | under the active connection list's lock and `registry_mutex`; `victim` is a ghost |
| `KIntr` | `cs` line 1401 → `lt` `logtb_set_tran_index_interrupt`: `tdes->interrupt = true` | the atomic store |
| `KWake` | `lt` `logtb_set_tran_index_interrupt`: `thread_check_suspend_reason_and_wakeup (..., THREAD_SLEEP_FUNC_SUSPENDED)` | the status check and the signal are under the entry lock |
| `KCount`, `kcnt` | `ss` `css_count_transaction_worker_threads` (first call of `ns` `net_server_wakeup_workers`) | the flag is read without a lock: its own step |
| `KWake2` | `ns` `net_server_wakeup_workers`: with a thread counted, the interrupt when it is not up, and the wake of the transaction's suspended thread (SLEEP and the other kinds its switch names) | the raise is the atomic store, the wake is under the entry lock; the model has SLEEP as the one suspended kind |
| `XIntr` | `ad` `stop`: `logtb_set_tran_index_interrupt (NULL, pin.tran_index, true)` for every session | as `KIntr` and `KWake`, in one step: no claim reads the order inside it |
| `ACount`, `acnt`, `aSaw` | `lm` `log_abort_all_active_transaction`: `css_count_transaction_worker_threads (thread_p, i, tdes->client_id)` | as `KCount`; `aSaw` is a ghost |
| `AAct`, `abortUnder` | `lm` the same loop: `css_push_external_task (... log_abort_task_execute ...)` or `repeat_loop` | by the shutdown's thread alone; `abortUnder` is a ghost |

Callers of the entry points (code-index `callers`, `34f91d675e`): `css_shutdown_conn_by_tran_index` is called by
`logtb_slam_transaction` (`cubrid killtran`, after its own `logtb_set_tran_index_interrupt`, which is an `XIntr`
before `KShut`) and by `xlogtb_kill_or_interrupt_tran` (KILL TRANSACTION). `css_count_transaction_worker_threads`
has eight call sites: `net_server_wakeup_workers` and `net_server_active_workers` (`ns`),
`connection_worker.cpp:1333` (a connection worker's close, never for a session), `lock_manager.c:3010` and `:3029`
(a deadlock victim waits for the other threads of its transaction: a session's callback request runs nested on
the session thread itself, which the count leaves out as the caller), `lm:1828` (`ACount`), and
`transaction_sr.c:736` and `:745` (`xtran_wait_server_active_trans`, the caller's own transaction).

The other sites of the predicate are written by one thread about itself and carry no step here:
`lt:3035` (the PL session hook of the thread that raises an interrupt), `session.c:3005` (the expired-session
error), `session.c:4175` (the PL session interrupt of a session's end).

### `LimitKill`

`se` is `src/session/session.c`, `ds` `src/connection/driver_session.cpp`; the other names are those of the table above. The
places are those of the merge of develop into `cas-merge` (workspace #754).

| Model step / variable | Code site | One step because |
|---|---|---|
| `anchor` | `cs` the exclusive access of `css_Active_conn_anchor` | the critical section itself |
| `Choose`, `force` | `se` `session_kill_for_rtmem_limit`: `force_destroy = true` | under the mutex of the session |
| `KLock` | `cs` `css_shutdown_conn_for_rtmem_limit`, `css_shutdown_conn_by_tran_index`: the search and `CONN_CLOSING` | under the anchor lock |
| `KShut`, `shut` | `ad` `registry_shutdown_session` | one system call under `registry_mutex` |
| `KRaise`, `intr` | `lt` `logtb_set_tran_index_interrupt` | the atomic store; it takes the index only, whoever has it. The same function wakes a thread in SLEEP (`resumed`) before the anchor lock is released; no other wait, so the wake is a choice of the step |
| `KUnlock`, `KWake`, `resumed` | `cs` `css_wake_session_of_tran` after the lock is released | it only wakes: the status check and the signal are under the entry lock |
| `Read`, `Suspend`, `Woken`, `WaitOver`, `Take`, `Reply`, `Eof` | as in `KillWake` | as in `KillWake` |
| `Leave` | the driver closes its socket | the environment |
| `Detach` | `ds` the end of the session: it lets go of its session state, before `Mark` | under the mutex of the session; from here the memory limit does not find the connection by its session, KILL TRANSACTION still finds it by its index |
| `Mark`, `conn` | `ds` the end of `driver_session_run` and `tool_session_end`, before `boot_unregister_client`: `css_begin_session_conn_end` | under the anchor lock |
| `Release`, `idx` | `bs` `xboot_unregister_client` → `logtb_release_tran_index` | under `TR_TABLE_CS`; it clears the interrupt |
| `FreeConn` | `cs` `css_free_conn` | under the anchor lock |
| `Reuse` | `lt` `logtb_assign_tran_index` for another client | under `TR_TABLE_CS` |
| `Remove`, `freed` | `se` `session_state_uninit`, from the session's own detach or from `session_remove_expired_sessions` | one caller, with `ref_count = 0`; possible from `Detach` on, before the index is given back |

`CBRD-28848-session-lifecycle` starts at `session_state_uninit`, which `Remove` stands for. The kill adds no owner of session
state and no way into that function, so its claims C1 to C4 hold as they are.

## Fault table

| Fault | Verdict |
|---|---|
| error return | `css_shutdown_conn_by_tran_index` returns `ER_FAILED` when no open connection has the index: no step of the model runs. `registry_shutdown_session` returns false for a connection that is not a session: the develop path, not modeled. |
| interrupt / query cancel | modeled: `KIntr`, `XIntr`, and `Check` wherever the statement reads it |
| lock timeout, deadlock victim | not applicable: no lock is requested in the mapped code. A statement waiting for a lock is woken by the deadlock detector's interrupt check (measured: 39–150 ms after the kill), outside the model |
| conditional latch failure | not applicable: no page is fixed |
| OOM | not applicable: the change allocates nothing |
| crash / `kill -9` | not applicable: nothing durable is written; a server crash ends every thread of the model |
| spurious wakeup | modeled: `SleepOver` (the wait returns without the interrupt's wake) and the loop back to `Check` or `Sleep` |
| concurrent DML, vacuum, checkpoint, HA log apply | not applicable: the mapped code reads no page |
| nested statement | a callback's request runs nested inside the outermost `enter_server`: `inreq` stays true (`ni` `fold_request_depth`) |
| the driver's next request | modeled: `Send` stays enabled after `KShut` |
| the session ends first | modeled: `Eof` before the killer's later steps (`witness-eof`; trace `idle-kill`) |

Environment assumptions: none. No liveness claim, so no fairness.

## Mutants

| cfg | Variant | Violates |
|---|---|---|
| `mutant-shut-only` | the fork before the change: the kill only shuts the socket | `KilledSeesInterrupt` (C1) |
| `mutant-shut-only-asleep` | the same | `KilledNotAsleep` (C2) |
| `mutant-gated` | the interrupt only when the count sees a running thread (the first draft of the fix): a request read and not yet entered is passed by | `KilledSeesInterrupt` (C1) |
| `mutant-wake-first` | the wake before the interrupt: the sleeper checks, finds none, and suspends between the two. The wake `net_server_wakeup_workers` sends to a counted thread (`ns`, `THREAD_SLEEP_FUNC_SUSPENDED` in its switch) would reach that sleeper too, so the mutant takes both away: C2 holds by either the order or the second wake | `KilledNotAsleep` (C2) |
| `mutant-pool-only` | the count leaves session threads out (before the change) | `NoAbortUnderRequest` (C3) |
| `mutant-pool-only-kill` | the same, with the gated kill | `KilledSeesInterrupt` (C1) |
| `KillRetry.mutant-pid-only` | pre-fix `b7ec9cc997`: retry checks only user/host/pid, ignoring `client_id`/`trid` | `NoRetrySlamAfterObservedReuse` (C4) |
| `KillRetry.mutant-no-signal-empty-ok` | returns `not_found` when slot is empty even after `signaled` | `StopWhenSlotEmptyAfterSignal` (C5) |
| `KillRetry.mutant-mismatch-slams` | slams on initial user/host/pid mismatch instead of returning error | `MismatchBeforeSignalErrors` (C6) |
| `LimitKill.mutant-no-session-branch` | the function as develop has it: the shutdown goes to a connection worker, which a session does not have | `LimitKilledIsShut` (C7) |
| `LimitKill.mutant-no-session-branch-live` | the same: an idle session stays with its memory | `KilledSessionFreed` (C10) |
| `LimitKill.mutant-raise-after-unlock` | the interrupt after the anchor lock is released, as `css_wake_session_of_tran` did | `InnocentNotHit` (C8) |
| `LimitKill.mutant-count-raise` | the same, only when a thread of the client was counted before (`net_server_wakeup_workers`) | `InnocentNotHit` (C8) |
| `LimitKill.mutant-end-keeps-open` | the session gives its index back while its connection is still open in the list | `InnocentNotHit` (C8) |
| `LimitKill.mutant-no-wake` | no wake after the interrupt | `LimitKilledNotAsleep` (C9) |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-interrupted` | the killed request took the interrupt and left the server half |
| `witness-woken-sleeper` | the kill found the request suspended in SLEEP and woke it |
| `witness-window` | the kill returned while the request was read and not yet entered |
| `witness-eof` | the session read its end of file |
| `witness-abort-waited` | the aborter counted the session thread and did not abort |
| `witness-served-after-shut` | a request sent after the shutdown is served |
| `LimitKill.witness-freed` | the killed session was freed |
| `LimitKill.witness-reused` | another session had the index before the killer woke anybody |
| `LimitKill.witness-woken` | the killed request was suspended and woken |

## Dead expressions

`KillWake`, `KillRetry`: none. `LimitKill`: the branches that only a mutant takes, explained at their lines.

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_kill_wake_paths.cpp` of the engine fork drives the code along the paths of this
directory (cubrid-unit-test `TLA-PATHS.md`); the path files are `unit_tests/tla_paths/CBRD-27430-kill/*.path`. The
server is booted in-process on a database of the test's own, and three threads with thread entries of the server
are the model's processes. Which model steps run engine code, and which are marks of the test:

| Step | In the path test |
|---|---|
| `Enter`, `Leave` | engine: the outermost `enter_server ()` / `exit_server ()` through `bridge_enter_server` / `bridge_exit_server` (`ni`) |
| `Sleep`, `Woken`, `SleepOver` | engine: `db_sleep ()`; the thread is parked at the step sites of its wait, `suspend.wait` and `suspend.woken` (`thread_entry.cpp` `thread_suspend_timeout_wakeup_and_unlock_entry`) |
| `Check` | engine: the interrupt `db_sleep ()` takes after its wait, or `logtb_is_interrupted (clear)` |
| `KIntr`, `KWake`, `KCount`, `KWake2` | engine: `css_wake_session_of_tran ()` (`cs`, the body of the session branch of `css_shutdown_conn_by_tran_index`, through `bridge_css_wake_session_of_tran`), parked at `kill.shut`, `interrupt.raised` (`lt`), `kill.woke`, `wakeup.counted` (`ns`) |
| `ACount` | engine: `css_count_transaction_worker_threads ()` |
| `XIntr` | engine: `logtb_set_tran_index_interrupt (NULL, tran, true)`, called by the test's own thread as `ad` `stop` calls it |
| `Reply` | the engine call of `registry_request_end` only: `logtb_set_tran_index_interrupt (thread, tran, false)` by the session's thread |
| `Send`, `Read`, `Eof`, the socket shutdown of `KShut` | marks of the test: the driver's socket and the CAS request loop are not in the test's process |
| `AAct` | mark of the test: the aborter's decision is `log_abort_all_active_transaction`'s, which runs only at a shutdown |

Compared after every step: `inreq`, `intr`, `resumed`, `acnt`, whether the session thread is suspended in SLEEP
(`spc = "susp"`), and where the killer is (`kpc`, by the site it is parked at). `kcnt` is a local of
`net_server_wakeup_workers` and is not compared.

Items: one per `witness-*` cfg (6), `mutant-*` cfg (6) and `witness-trace-*` cfg (4), and
`reject-sleep-kill-wake-dropped`. The other four reject cfgs corrupt a value or the order of a recorded run;
`tools/tla/tla2path --reject` writes a path only for a run with one event dropped, so they have no item
(the count they flip is what `mutant-pool-only` and `witness-abort-waited` compare). The mutant patches are
`unit_tests/tla_paths/CBRD-27430-kill/mutants/{shut_only,gated,pool_only,wake_first}.patch`.

## Bounds

`MaxReq = 2` (the driver's requests), scale `MaxReq = 3`; one session, one killer, one aborter. Apalache checks
`IndInv` for `MaxReq \in 1..4`, both values of `WithAbort`, `Mutant = "none"`.

`LimitKill`: `MaxReq = 2`, scale 3, liveness 1; one killed session, one innocent, one killer. Apalache checks `IndInv` for `MaxReq
\in 1..4`. The liveness claim needs weak fairness of the session's own steps, the killer and the daemon. The end of a wait by itself
(`WaitOver`) has none.

`LimitKillTrace` reads the events of the killed session, of the killer and of the next login on the index. Not logged: `Leave`, and
`Detach`, which the trace spec takes as a hidden step.

## Result

2026-12-29: `tools/tla/tla-check --final docs/tla/CBRD-27430-kill` → `RESULT: OK (scale: simulated 5 min, 298037 traces)`, 53 cfgs, 0
failed, run dir `.git_ignored_dir/scratch/tla/CBRD-27430-kill-20261229-224251-4039206`. `LimitKill` has 19 of them: 6 mutants rejected,
3 witnesses reached, 3 recorded runs accepted, 3 corrupted runs refused, `IndInv` inductive (Apalache, `MaxReq` 1..4). TLAPS 요청 없음.

The recorded runs of `LimitKill` come from an instrumented optdebug build of `cas-merge` `a517a40e8b` (75 added lines, libcubrid
`a08165b87939`): `runtime_memory_limit` kills a session that is idle (70 events), waits in SLEEP (81) and runs statements (494), beside an
innocent session with 475 statements and no error. The first record refused the model: the build frees the session state at the
session's own detach, before the index is given back, and `logtb_set_tran_index_interrupt` itself wakes a SLEEP. `Detach`, `Remove` and
`KRaise` were corrected; no claim and no engine line changed.

2026-12-10: `tools/tla/tla-check docs/tla/CBRD-27430-kill` → `RESULT: OK`, 24 cfgs, 0 failed, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-kill-20261210-100658-2880329` (the run after `KWake2` was given the wake
`net_server_wakeup_workers` sends to a counted SLEEP waiter; the run before it,
`CBRD-27430-kill-20261210-072929-1957093`, was `RESULT: OK` too). TLAPS 요청 없음.

- `KillWake.cfg`: 4216 distinct states, depth 19. `scale-3`: 7836 distinct states, depth 22.
- `apalache-indinv`: IndInv inductive over `MaxReq` 1..4, both values of `WithAbort`.
- 6 mutants rejected, 6 witnesses reached, 4 recorded runs accepted, 5 corrupted runs refused.
- Engine: fork branch `wip/687-request-thread-predicate` `34f91d675e`; the traces ran on its instrumented optdebug
  build (`tools/fold-v2/harness/r687/instrumented.diff`, 133 added lines, libcubrid `14e616a2e00d`), recorded by
  `tools/fold-v2/harness/r687/probe.sh` and cut by `trace_cut.py` (`traces/`):
  - `sleep-kill`, `longq-kill`, `idle-kill`: KILL TRANSACTION against a session in `SELECT SLEEP (30)`, in a long
    query, and idle inside its transaction.
  - `stop-abort`: `cubrid server stop` with `shutdown_wait_time_in_secs=60` against a session whose interrupted
    SLEEP stays 66 s inside its request (`CUBRID_TLA_HOLD_MS`, a delay of the instrumented build): the aborter
    counts 1 and does not abort. The run ends in an assert of `concurrency_slot_pool::leave_request` when the
    session thread leaves its request, after the trace's last event: the shutdown went on under a session it had
    not drained (`ad` `stop`, the `!drained` branch), which this model does not claim. The landed change
    (`d5d97d3225`, the same diff rebased, plus that branch) ends the server there instead (`_exit (0)`, ADR 0090,
    `docs/tla/CBRD-27430-B1a` `StopExit`): the same scenario on its instrumented build stops in 61.2 s with no
    assert and never reaches the abort stage, so `stop-abort` is a run of `34f91d675e` only.
  - `stop-abort-pool-only` (refused): the same run with `CUBRID_TLA_MUTANT=pool_only`, the count as it was before
    the change: the aborter counts 0 under the request and aborts (the build asserts in
    `qmgr_clear_trans_wakeup`).
- Path tests: `## Path tests`; 17 items and their memory-check twins, engine fork local branch `wip/687-unit`
  (handed to [폴드 하네스를 unit_tests/fold 로 옮긴다](https://github.com/xmilex-git/workspace/issues/697)).
- sha256: `KillWake.tla` `4489f7d3798b…`, `KillWakeTrace.tla` `b944a16b0e36…`, `KillWakeTraceData.tla`
  `8191775e3600…`.

### `KillRetry` (`b7ec9cc997`, C4–C6)

2026-12-19, `tools/tla/tla-check --final docs/tla/CBRD-27430-kill`: **`RESULT: OK`**, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-kill-20261219-182042-1890501` (all `KillWake*`/`KillWakeTrace*` cached).

- `KillRetry.cfg`: 5307/2670 states, depth 11. `KillRetry.scale-3.cfg`: 23316/10734 states, depth 15.
- `KillRetry.apalache-indinv`: PASS (4 s). TLAPS 요청 없음.
- 3 mutants rejected by TLC and 3/3 killed by `tools/tla/mutant-paths` (`pid_only`, `no_signal_empty_ok`, `mismatch_slams`; `RESULT: OK`).
- 4 witnesses reached (`witness-empty-after-signal`, `witness-mismatch`, `witness-reuse-stops`, `witness-same-client-retries`).
- Unit path tests: `tla_KillRetry*` 14/14 PASS (`+ _mc`); `tla_KillWake*` regression PASS.
- Spec sha256: `KillRetry.tla` `6fd487484a4e...`.
