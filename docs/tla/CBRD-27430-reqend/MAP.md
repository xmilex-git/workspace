# CBRD-27430 reqend — the request boundary of a fold session sends the deferred wake of self-lock waiters

Map ticket [폴드 요청 경계가 develop 의 요청 시작·끝 처리를 한다](https://github.com/xmilex-git/workspace/issues/686),
part of [CAS 폴드 재이식 지도](https://github.com/xmilex-git/workspace/issues/618); it blocks the
[final gate](https://github.com/xmilex-git/workspace/issues/662). On develop an undo of a transaction (a rollback
to a savepoint, a failed statement) defers the wake of the writers that wait on its self-lock to the end of its
next request that writes a row (CBRD-27654): the row write keeps the due epoch in its thread
(`deferred_wake.request.epoch_seen`), and `css_internal_request_handler` sends the wake when the request returns.
The same boundary resets what a request has waited on one lock owner (`lock_reset_request_state`). A fold session
thread calls the server functions itself, so neither ran: a waiter slept until the owner's commit, and a request
inherited the waits of the one before it.

The change (fork `cas-fold-v2`, `a4b4dcf2c4`): the outermost `enter_server` resets the request state
(`css_set_thread_info`) and the outermost `exit_server` sends the wake (`lock_deferred_wake_on_request_end`) and
resets again. A callback's request runs on the same thread inside the request that raised it, where develop gives
it a worker thread of its own: `lock_nested_request_begin` keeps the epoch and the recheck record of the request
below aside and starts with none, `lock_nested_request_end` sends the wake due at the nested request's own row
write and puts the request below back. The model is limited to items 1 and 2 of the ticket; the thread's other
request state (trackers, private heap, statistics, status) is written by its own thread only and is checked by the
smoke (`tools/fold-v2/harness/r686`).

Module `ReqEnd`: one owner transaction (its session thread and one pool thread of a parallel task), the waiters
on its self-lock as one flag, and the deadlock detector. Decisions (orchestrator and user, 2026-12-10, by
`principles.md` "CAS fold keeps develop's behavior"):

- Round 1 Q1: a nested request's end sends the wake of its own row write, as develop's callback request does
  (neither "outermost end only" nor "every end sends what the thread holds": mutants `outer_only`, `nested_all`).
- Round 1 Q2: claims C1–C4, and C5 for the nested request; no liveness claim and no fairness assumption (every
  claim is a safety property of a request's end).
- Round 2 Q3 (user: "추천대로"): the epoch a parallel task hands over while its reserver is inside a callback goes
  out at the callback request's end, earlier than develop (the end of the outer statement). `StrictC5 = FALSE`;
  `witness-strict-stray` shows the trace, and the difference is a spec-change line of the final gate.

## Claim and sources

| Claim | Property | Kind | Sentence | Source |
|---|---|---|---|---|
| C1 | `Sent`, `AllClear` | safety | When the outermost request ends, the session thread holds no epoch, and the wake that was due at a row write of the request has gone out or the transaction's end has cleared it. | #686 item 1; `lock_manager.c` `lock_deferred_wake_mark` ("woken at the end of our next request that writes a row"), `lock_deferred_wake_on_request_end` |
| C2 | `NoStrayWake` | safety | After an undo the wake goes out only at the end of a request that wrote a row, at the transaction's end, or from the deadlock detector: a request's end never sends the wake of a row write of another request of its own thread. | #686 concurrency note; `lock_wait_transaction_mvccid_loop` Note ("while the owner's wake is deferred, a recheck waits again") |
| C3 | `RecFresh` | safety | A request starts with an empty recheck record: the time an earlier request waited on a lock owner does not shorten its lock timeout. | #686 item 2; `lock_wait_transaction_mvccid_loop` Note ("Waits on one owner in one request share one lock timeout"); develop measured (`harness/r686/smoke-develop.log` W2: 10025 ms = 4 s + the whole 6 s) |
| C4 | `Sent`, `AllClear` | safety | The epoch a parallel task hands to the session thread goes out at the end of the request that reserved the pool; after the outermost request no thread of the transaction holds an epoch. | `lock_end_parallel_task` ("goes out at the end of the request of the thread that reserved the pool") |
| C5 | `Sent`, `NoStrayWake`, `OuterKept` | safety | A nested request's end sends the wake due at its own row write, and leaves the epoch of the request below as it was; an epoch the session thread kept at a row write goes out only at the end of the request that wrote the row. | round 1 Q1 (c) and Q2, round 2 Q3 (a); develop measured (`harness/r686/smoke-develop-w3.log`: the waiter goes on 16 ms after the UPDATE inside a procedure that runs 3.8 s more) |

Not claimed: that a wake is sent at all when the request that saw the epoch keeps a different, older one (a
request keeps the first epoch it sees; the later one stays due for the next request, as on develop), and when the
session thread waits (the model has no time). Which waiter reads first after a wake is the lock manager's.

## Refinement map

`lm` is `src/transaction/lock_manager.c`, `ni` `src/communication/network_interface_cl.c`, at `a4b4dcf2c4`.
The change landed as `6b9ce2cdfa` (the same diff on `d02e7f1a2b`, whose 16 files share none with the 5 of this
change): every site below and the caller lists were read again there with code-index and are the same.

| Model step / variable | Code site | One step because |
|---|---|---|
| `due`, `last` | `lm` `lk_tran_deferred_wake` `m_epoch`, `m_last_epoch` of `lk_Gl.tran_lock_table[tran_index]` | `m_epoch` is read and written with atomics only; `m_last_epoch` only by the transaction's own request thread |
| `seen` | the session thread's `deferred_wake.request.epoch_seen` | atomics only: its own thread and the pool threads of its tasks write it |
| `rec` | the session thread's `deferred_wake.request.recheck` | its own thread only |
| `svSeen`, `svRec` | `lm` `lk_outer_request_states` (thread_local) | its own thread only |
| `depth` | `ni` `fold_request_depth` (thread_local) | its own thread only |
| `ReqBegin` | `ni` `enter_server`, `fold_request_depth` 0 → 1: `css_set_thread_info` → `lm` `lock_reset_request_state` | no task of the thread is alive between two requests (a request waits for its tasks to retire), so the store of `epoch_seen` meets no other writer |
| `NestBegin` | `ni` `enter_server`, depth > 0 → `lm` `lock_nested_request_begin` | one `__atomic_exchange_n` of `epoch_seen`; the rest is the thread's own memory |
| `Undo` | `lm` `lock_deferred_wake_mark` → `mark ()` (`log_abort_partial`, `log_sysop_abort_and_defer_wake`) | one atomic store; only the transaction's own request thread marks |
| `RecWait` | `lm` `lock_recheck_add_waited` | the thread's own record |
| `WriteRead`, `WriteCas` | `lm` `lock_deferred_wake_on_row_write`: the load of `epoch_seen` and of `due_epoch ()`, then the CAS | two atomics, with a task's hand-off possible in between |
| `PoolStart`, `plvl` | the request reserves a parallel pool and a pool thread pops its task (`px_worker_manager.cpp` `worker_manager::pop_task`, which ends with `lock_end_parallel_task`) | a ghost: only which request the task belongs to |
| `PWriteRead`, `PWriteCas` | `lm` `lock_deferred_wake_on_row_write` on the pool thread | as `WriteRead`/`WriteCas` on the task's own `epoch_seen` |
| `PEndX`, `PEndHand` | `lm` `lock_end_parallel_task`: the exchange of the task's epoch, then the CAS into the reserver's | two atomics |
| `EndX` | `ni` `exit_server` → `lm` `lock_deferred_wake_on_request_end` (outermost) or `lock_nested_request_end` (nested): the `__atomic_exchange_n` | one atomic |
| `EndSend` | `lm` `lock_deferred_wake_send`: `take (epoch)`, then `lock_wake_mvccid_waiters` | the take is one CAS; the waiters are woken after it and read again whatever they find |
| `EndRestore` | `lm` `lock_nested_request_end`: the record, then the store of the saved epoch when there was one | one atomic store |
| `EndReset` | `ni` `exit_server`, depth 1 → 0: `css_set_thread_info` again | as `ReqBegin` |
| `TxnEnd` | `lm` `lock_deferred_wake_clear` (`lock_unlock_all`, `log_commit_local`) | one atomic store by the request that ends the transaction |
| `Deadlock` | `lm` `lock_send_deadlock_wakes` → `lock_deferred_wake_send` | the take is one CAS |
| `WaiterSleep`, `waiting` | a writer of another transaction in `lock_wait_transaction_mvccid_loop` | a flag: the claims read only whether a wake went out |

Callers of the entry points (code-index `callers`, `a4b4dcf2c4`): `lock_deferred_wake_on_request_end` —
`css_internal_request_handler` (a request off the wire, unchanged), `exit_server`, `lock_nested_request_end`;
`lock_reset_request_state` — `css_set_thread_info` only; `lock_nested_request_begin`/`end` — `enter_server` /
`exit_server` only; every `enter_server` is paired with an `exit_server` on each return path of its function
(the functions of `ni` have one exit after the x function).

## Fault table

| Fault | Where | Modeled |
|---|---|---|
| error return | the request fails: `exit_server` rolls the transaction back (`abort_tran_on_error`) before the end steps | `TxnEnd` then `EndX`: the clear makes the take fail |
| interrupt / query cancel | the request returns through the same `exit_server` | no separate step: the end steps do not depend on how the request ended |
| lock timeout, deadlock victim | a waiter of another transaction gives up | not modeled: `waiting` is only a flag; the owner's steps do not read it |
| deadlock detection | `lock_resolve_cycle_by_wake` takes a due wake at any time | `Deadlock` |
| conditional latch failure, OOM (but below), crash, checkpoint, HA apply, vacuum | — | not applicable: the steps touch thread entries and the lock table's atomics only, nothing durable and no page |
| OOM | `lock_nested_request_begin` `push_back` | not modeled: `std::vector` growth throws, which the server does not survive anywhere; the stack is as deep as callbacks nest |
| spurious wakeup | a waiter woken with nothing changed reads again and waits again | not modeled: outside the claims |
| concurrent DML | other transactions' waiters | `WaiterSleep`, `Deadlock` |
| nested statement (SP SQL from the client) | a callback's request inside the outermost one | `NestBegin` .. `EndRestore` |
| parallel task ends while its reserver is inside a callback | `lock_end_parallel_task` CAS into the nested request's `epoch_seen` | `PEndHand` at `depth > plvl` (`witness-handed-in-callback`, `witness-task-wake-in-callback`, `witness-hand-dropped`) |

Environment assumption: a request ends only after the tasks of the pools it reserved have retired (`EndX`'s
guard; `mutant-end-before-tasks` shows C4 needs it; `lock_end_parallel_task`: "it waits for this task to retire").
No fairness is assumed (no liveness claim).

## Mutants

| cfg | Variant | Violates |
|---|---|---|
| `mutant-no-boundary`, `mutant-no-boundary-clear` | the fold before the change: no reset, no wake at the end, nested requests share the state | `Sent`, `AllClear` (C1) |
| `mutant-no-end-wake` | the outermost end resets without sending | `Sent` (C1) |
| `mutant-no-reset` | no reset at the two ends of the outermost request | `RecFresh` (C3) |
| `mutant-outer-only`, `mutant-outer-only-rec` | round 1 (a): nested requests share the outer state, only the outermost end sends | `Sent` (C5), `RecFresh` (C3) |
| `mutant-nested-all` | round 1 (b): a nested end sends whatever the thread holds | `NoStrayWake` (C2, C5) |
| `mutant-no-restore` | the nested end does not put the saved epoch back | `OuterKept` (C5) |
| `mutant-restore-cas` | the nested end puts the saved epoch back only when the field is empty: a task's hand-off in between drops the epoch the request below had kept | `OuterKept` (C5) |
| `mutant-end-before-tasks` | a request ends while a task of it runs | `Sent` (C4) |

## Witnesses

| cfg | Outcome reached |
|---|---|
| `witness-outer-wake`, `witness-nested-wake` | a wake goes out at an outermost end; at a nested end |
| `witness-handed`, `witness-handed-in-callback` | a task hands its epoch over; while its reserver is inside a callback |
| `witness-task-wake-in-callback` | the epoch of an outer request's task goes out at a nested end (round 2 Q3) |
| `witness-hand-dropped` | a hand-off that landed inside a callback gives way to the epoch the request below had kept |
| `witness-strict-stray` | with `StrictC5 = TRUE` the case of Q3 violates `NoStrayWake`: the option the user did not take |

## Dead expressions

| Lines | Why |
|---|---|
| ReqEnd.tla:110, ReqEnd.tla:253 | the request boundary without its reset: `mutant-no-reset`, `mutant-no-boundary` only |
| ReqEnd.tla:122 | a nested request that saves nothing: `mutant-outer-only`, `mutant-nested-all`, `mutant-no-boundary` only |
| ReqEnd.tla:200 | the outermost end without the exchange: `mutant-no-end-wake`, `mutant-no-boundary` only |
| ReqEnd.tla:204 | a nested end without the exchange: `mutant-outer-only`, `mutant-no-boundary` only |

## Path tests

> Note (2026-12-20): `unit_tests/tla_paths/` and its TLA-only engine hooks were removed from engine PR #7837 (`aa763905c4`); kept here as historical verification record.

`unit_tests/tla_paths/test_req_end_paths.cpp` of the engine fork drives the code along the paths of this directory
(cubrid-unit-test `TLA-PATHS.md`, map ticket [#703](https://github.com/xmilex-git/workspace/issues/703)); the path
files are `unit_tests/tla_paths/CBRD-27430-reqend/*.path`. The server is booted in-process on a database of the
test's own; the session thread and one pool thread of its transaction are two threads with thread entries of the
server. Every step of the model runs in the server process. Which steps run engine code, and which are marks of the
test:

| Step | In the path test |
|---|---|
| `ReqBegin`, `NestBegin` | engine: `enter_server ()` through `bridge_enter_server` (`ni`) |
| `Undo` | engine: `lock_deferred_wake_mark ()` |
| `RecWait` | engine: `lock_recheck_add_waited ()` through `bridge_lock_recheck_add_waited` (`lm`) |
| `WriteRead`, `WriteCas`, `PWriteRead`, `PWriteCas` | engine: `lock_deferred_wake_on_row_write ()`, parked at `reqend.write.read` between the load of the due epoch and the CAS |
| `PEndX`, `PEndHand` | engine: `lock_end_parallel_task ()`, parked at `reqend.task.exchanged` between its exchange and its hand-off; a task that saw no epoch returns at its first step |
| `EndX`, `EndSend`, `EndRestore`, `EndReset` | engine: `exit_server ()` through `bridge_exit_server`, parked at `reqend.end.exchanged` (after the exchange in `lock_deferred_wake_on_request_end ()`) and `reqend.end.sent` (after the send) |
| `TxnEnd` | engine: `lock_deferred_wake_clear ()` |
| `PoolStart` | mark: a ghost (which request the task belongs to) |
| `WaiterSleep` | mark: the writer of another transaction; with a real waiter the wake is the fold items `test_fold_request_boundary_waiterwakesatendofnextrequest` and `test_fold_request_boundary_waiterwakesatendofnestedrequest` |
| `Done` | mark: no code |
| `Deadlock` | no path of the directory takes it; the driver has no step for it |

Compared after every step: `seen`, `pseen` (the two threads' `epoch_seen`), `due`, `last` (through
`bridge_lock_deferred_wake_epochs`, as the distance from what the transaction table's entry had counted before the
path), whether the recheck record is empty (`rec`), and where each thread is (`pc`, `ppc`, by the site it is parked
at). The saved states of the levels below (`svSeen`, `svRec`) are thread-local to the session thread and are not
compared; what they hold shows in `seen` and `rec` after `EndRestore`. `depth` is `fold_request_depth`, a
thread-local of `ni`, and is not compared.

| cfg | ctest item | Note |
|---|---|---|
| 7 `witness-*` | `tla_ReqEnd.witness-<name>` and `_mc` | followed to the end |
| `mutant-no-boundary`, `-no-boundary-clear`, `-no-end-wake`, `-no-reset`, `-outer-only`, `-outer-only-rec`, `-nested-all`, `-no-restore`, `-restore-cas` | `tla_ReqEnd.mutant-<name>` and `_mc` | left by the code; patches `mutants/{no_boundary,no_end_wake,no_reset,outer_only,nested_all,no_restore,restore_cas}.patch`; `tools/tla/mutant-paths` `RESULT: OK`, 9 of 9 followed to the end on their own build (2026-12-11, engine `81cd088a9f`) |
| `mutant-end-before-tasks` | none | the mutant of the environment assumption, not of the mapped code: the driver orders the two threads, so the code without a defect follows this path too. The code that keeps the assumption is `px_worker_manager.cpp:107-116` `worker_manager::wait_workers ()` (called by `release_workers ()`, `:94`) and the order of `pop_task ()` `:128-130` (`lock_end_parallel_task ()` before the count of active tasks drops) (orchestrator 2026-12-11). Probe 2026-12-11 (engine `d6dc2658d7`, optdebug unit build): with the loop of `wait_workers ()` removed, the whole `fold` and `tla` labels (733 items) fail 16 items, all `fold`, no `tla`: `test_fold_planner_conf_tm_{no,yes}`, `_conf16` and their `_mc` (8), and the `_mc` items `test_fold_util_load_{loaddb,loaddbtwoatonce,unloadeddataloadsagain,unloaddbextractorthreadscompressedandprocesses}` and the same four of `test_fold_util_remote_` (8); patch `.git_ignored_dir/patches/ws703-probes/q5-no-wait.patch`. So the wait is kept by fold items; none of them names the deferred wake of C4 |
| `witness-trace-w1`, `-w2`, `-w3` | `tla_ReqEndTrace.witness-trace-<run>` and `_mc` | generated without `-difftrace` from a scratch copy; a step the run did not log (`Hidden`) is told by where it takes the session thread |
| `reject-w1-send-dropped` | `tla_ReqEndTrace.reject-w1-send-dropped` and `_mc` | the code cannot take `EndReset` from `reqend.end.exchanged` |
| `reject-w2-boundary-dropped`, `reject-w3-restore-flipped` | none | `tools/tla/tla2path --reject` writes a path only for a run with one event dropped: the first drops two, the second changes a value |
| `ReqEnd` (base), `scale-2`, `apalache-indinv` | none | not paths: the exhaustive check and the inductive proof |

## Bounds

`ReqEnd.cfg`: 2 epochs (undos), 2 outermost requests, 2 nested requests, depth 2, 1 task. `scale-2`: 3 epochs,
3 nested requests, depth 3, 2 tasks. The inductive check (Apalache, `apalache-indinv`): `MaxEpoch` 1..3, `MaxReq`
1..3, `MaxNest` 0..3, `MaxDepth` 1..3, `MaxTask` 0..2. One pool thread at a time: two tasks of one pool hand over
one after the other through the same CAS, and the second finds the field taken. Not covered: a transaction's
other request threads on develop's wire path (a fold session has one thread; a CS client's requests are the code
before the change), and the order in which woken waiters read.

## Trace validation

Instrumented build: a scratch worktree of `a4b4dcf2c4` with `tools/fold-v2/harness/r686/instrumented.diff` (lines
added only), optdebug, its own prefix (libcubrid `d218b78e6e11`). `harness/r686/tla/record.sh` starts the server
with `CUBRID_TLA_TRACE` and runs one experiment of `smoke_r686.sh`; `tla/extract.py` keeps the events of one
transaction index. `ReqEndTrace` reads a run with `WriteRead`, a row write that finds no wake due, a request's end
that holds no epoch, and `WaiterSleep` unseen.

| Run | What it did | Events | Accepted |
|---|---|---|---|
| `w1` | the owner A: savepoint, update, rollback to it (`Undo`), update of another row (`WriteCas ok=1`), whose request end takes the wake (`EndX e=1`, `Send hit=1`); 10 s later the commit | 567 | `witness-trace-w1` |
| `w3` | A's second row write is the UPDATE of a PL/CSQL procedure: `NestBegin`, `WriteCas ok=1`, `EndX e=1`, `Send hit=1`, `EndRestore seen=0` inside the outermost request, which runs 3.8 s more; 24 nested requests | 1000 | `witness-trace-w3` |
| `w2` | the waiter B: a recheck cut its wait short (`RecWait`), its next request starts with the record empty and waits the whole lock timeout | 210 | `witness-trace-w2` |
| `w1-send-dropped` | `w1` without its `Send` event | 566 | refused (`reject-w1-send-dropped`) |
| `w3-restore-flipped` | `w3` with the `EndRestore` after the nested wake saying the thread still holds an epoch | 1000 | refused (`reject-w3-restore-flipped`) |
| `w2-boundary-dropped` | `w2` without the `EndReset` and `ReqBegin` between the recheck's request and the next | 208 | refused (`reject-w2-boundary-dropped`) |

Code mutants of the same build (`CUBRID_TLA_MUTANT`), each the runtime side of a model mutant:

- `no_reset` (`lock_reset_request_state` skipped on a session thread): `smoke_r686.sh W2` fails, the second
  statement times out after 2.1 s of its 6 s (6091 ms in all, against 10077 ms) — `mutant-no-reset`.
- the fold before the change (`3b9dd02ffc`, `harness/r686/smoke-before.log`): W1 12010 ms, W3 4106 ms —
  `mutant-no-boundary`.

Actions no run reached, with the reason:

- `PoolStart`, `PWriteRead`, `PWriteCas`, `PEndX`, `PEndHand` with an epoch, and with them the hand-off inside a
  callback (round 2 Q3): no statement tried made a pool thread ask for a row write lock. Tried on the instrumented
  build with `parallelism=4`, a 120000-row table, after an undo: `update /*+ parallel(4) */ big set v=v+1 where
  v >= 0 and id > 100` (119900 rows) and `select /*+ parallel(4) */ ... for update`: the one `WriteCas` came from
  the session thread, and `lock_end_parallel_task` never held an epoch. These steps are `lock_manager.c` before
  the change, checked by TLC only.
- `WriteCas` with `ok=0` (the CAS loses to a hand-off) and `EndRestore` with an epoch put back: need the pool
  steps above, or an outer request that wrote a row before its callback; `w3`'s outer request (the CALL) writes
  none.
- `Deadlock`: no deadlock cycle through a transaction with a due wake was built.
- `Send hit=0` of a request's own end: the transaction's end clears the wake first only when the request that
  saw the epoch also commits; not in these runs.

## Result

2026-12-10: `tools/tla/tla-check docs/tla/CBRD-27430-reqend` → `RESULT: OK`, 26 cfgs, 0 failed, run dir
`.git_ignored_dir/scratch/tla/CBRD-27430-reqend-20261210-013259-3867739`. TLAPS 요청 없음.

- `ReqEnd.cfg`: 131166 distinct states, depth 33. `scale-2`: 22073698 distinct states, depth 45.
- `apalache-indinv`: IndInv inductive over `MaxEpoch` 1..3, `MaxReq` 1..3, `MaxNest` 0..3, `MaxDepth` 1..3,
  `MaxTask` 0..2.
- 10 mutants rejected, 7 witnesses reached, 3 recorded runs accepted, 3 corrupted runs refused.
- Engine: fork `cas-fold-v2` `a4b4dcf2c4`; the traces ran on its instrumented optdebug build (libcubrid
  `d218b78e6e11`).
- sha256: `ReqEnd.tla` `c46a71a8c1cd…`, `ReqEndTrace.tla` `5b681139244d…`, `ReqEndTraceData.tla` `2c688f70f33a…`.
